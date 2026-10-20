import Foundation

/// Restauracao de uma skill que o LOCK ainda conhece mas o DEPOSITO perdeu (o incidente de 12/10). Usa so o que existe:
/// uma copia real em outro lugar da maquina (de outro harness, plugin, backup) e o proprio hash do lock para provar que e a certa.
/// O app nao guarda copias proprias nem cria espelho: copia (clone APFS, barato) de volta para o deposito e pronto.
public struct RestoreCandidate: Equatable, Sendable {
    public let name: String            // nome da pasta no deposito
    public let source: String          // diretorio REAL de onde copiar
    public let tool: String
    public let verified: Bool          // tree SHA local == skillFolderHash do lock (prova de que e o conteudo upstream)
    public let expectedHash: String?
    public let localHash: String?
    /// Pasta REAL na raiz global de uma ferramenta, sem prova de que a skill vivia no deposito (nenhum atalho quebrado com o nome).
    /// E onde o `skills` a instalou: com UM destino so (ex.: `-a claude-code`) ele grava a pasta ali, sem deposito (cli.mjs,
    /// `uniqueDirs.size <= 1` -> copy). Nao e "perdida": nunca entra em lote; copiar para o deposito so por clique confirmado.
    public var outsideDepot = false
    /// Pode entrar em restauracao em lote/automatica: copia provada pelo hash do lock E a skill de fato saiu do deposito.
    public var autoRestorable: Bool { verified && expectedHash != nil && !outsideDepot }
}

/// A acao (`done`) aconteceu ou foi decidida, mas o historico duravel nao foi gravado. Nunca confundir com "a acao falhou".
public struct HistoryNotRecorded: Error, CustomStringConvertible {
    public let done: String, underlying: Error
    public var description: String { "\(done) — mas o histórico não foi gravado: \(underlying)" }
}

public enum Restore {
    public enum Refused: Error, Equatable {
        case unverifiedNeedsConfirmation, exists(String), hashMismatchAfterCopy(expected: String, got: String?), sourceMissing(String), badName(String),
             sourceInsideDepot(String), tooLarge(String), containsSymlink(String), unreadable(String)
    }

    /// Valida o nome como UMA pasta do deposito: o mesmo alfabeto que `SkillsCommands` aceita (assim o que o app restaura tambem pode ser
    /// removido/atualizado depois pelo CLI), sem separador, sem `..`, sem ponto inicial (`.restore-*`/`.sm-*` sao staging).
    static func safeName(_ n: String) -> Bool {
        // Ponto inicial e legitimo (`.clawness` e uma skill real do usuario); so os prefixos de staging do proprio app sao reservados.
        n.range(of: #"^[A-Za-z0-9.][A-Za-z0-9._-]{0,127}$"#, options: .regularExpression) != nil && !n.contains("..") && n != "."
            && !stagingPrefixes.contains { n.hasPrefix($0) }
    }
    static let stagingPrefixes = [".restore-", ".sm-", ".tmp-"]

    /// Sobras de uma restauracao interrompida (`.sm-restore-*` na pasta-pai do deposito, com mais de 1 h). So pastas com ESSE prefixo,
    /// nunca seguindo link: o app nao apaga nada que nao tenha criado.
    static func cleanStaleStaging(in parent: URL, olderThan age: TimeInterval = 3600, now: Date = Date()) {
        let fm = FileManager.default
        for n in (try? fm.contentsOfDirectory(atPath: parent.path)) ?? [] where n.hasPrefix(".sm-restore-") {
            let u = parent.appendingPathComponent(n)
            guard let a = try? fm.attributesOfItem(atPath: u.path), a[.type] as? FileAttributeType == .typeDirectory,
                  let m = a[.modificationDate] as? Date, now.timeIntervalSince(m) > age else { continue }
            try? fm.removeItem(at: u)    // sobra propria; falha aqui so deixa a sobra para a proxima vez
        }
    }

    /// Teto de bytes de uma restauracao NAO verificada (a verificada tem o orcamento do `GitTree`): `allowUnverified` nao pode
    /// copiar um disco inteiro para dentro do deposito.
    static let maxUnverifiedBytes = 256 << 20

    /// Percorre a origem SEM seguir links: nil = estourou o limite; qualquer symlink interno e reportado (o instalador desreferencia,
    /// o app nao planta link que pode sair das raizes).
    /// Pasta ilegivel no meio PROPAGA (`Refused.unreadable`): pular em silencio subestimaria o tamanho e esconderia um link la dentro.
    static func inspectSource(_ root: URL, limit: Int) throws -> (size: Int?, symlink: String?) {
        var total = 0, unreadable: String?
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
                                                      errorHandler: { u, _ in unreadable = u.path; return false }) else { throw Refused.unreadable(root.path) }
        for case let u as URL in en {
            let v: URLResourceValues
            do { v = try u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]) } catch { throw Refused.unreadable(u.path) }
            if v.isSymbolicLink == true { return (total, u.path) }
            if v.isRegularFile == true { total += v.fileSize ?? 0; if total > limit { return (nil, nil) } }
        }
        if let unreadable { throw Refused.unreadable(unreadable) }
        return (total, nil)
    }

    /// Copia `candidate` para `depot/name` via staging na MESMA pasta (rename atomico, mesmo volume). Nunca sobrescreve: se o destino
    /// existir (reinstalacao concorrente), recusa. Candidata verificada e RECHECADA depois de copiar (staging == hash do lock).
    /// Nao verificada exige `allowUnverified` (confirmacao explicita do usuario).
    @discardableResult
    public static func apply(_ c: RestoreCandidate, depot: URL, allowUnverified: Bool = false) throws -> URL {
        let fm = FileManager.default
        guard safeName(c.name) else { throw Refused.badName(c.name) }
        // "verificada" sem hash esperado nao prova nada: tratada como nao verificada (exige confirmacao).
        let verified = c.verified && c.expectedHash != nil
        guard verified || allowUnverified else { throw Refused.unverifiedNeedsConfirmation }
        guard LinkOps.isDirectory(URL(fileURLWithPath: c.source)) else { throw Refused.sourceMissing(c.source) }
        // A origem nao pode ser o proprio deposito, estar dentro dele nem conter ele (alias do deposito != copia independente).
        let src = URL(fileURLWithPath: c.source).resolvingSymlinksInPath().path, dep = depot.resolvingSymlinksInPath().path
        guard src != dep, !src.hasPrefix(dep + "/"), !dep.hasPrefix(src + "/") else { throw Refused.sourceInsideDepot(c.source) }
        let probe = try Restore.inspectSource(URL(fileURLWithPath: src), limit: maxUnverifiedBytes)
        if let link = probe.symlink { throw Refused.containsSymlink(link) }
        if !verified, probe.size == nil { throw Refused.tooLarge(c.source) }
        let dest = depot.appendingPathComponent(c.name)
        if (try? fm.attributesOfItem(atPath: dest.path)) != nil { throw Refused.exists(dest.path) }   // lstat: pega ate link quebrado
        // staging FORA do deposito (na pasta-pai, mesmo volume => rename atomico): uma sobra de crash nunca vira "skill" inventariada
        cleanStaleStaging(in: depot.deletingLastPathComponent())
        let staging = depot.deletingLastPathComponent().appendingPathComponent(".sm-restore-\(UUID().uuidString)")
        do {
            try fm.copyItem(at: URL(fileURLWithPath: src), to: staging)   // clone APFS quando possivel
            // A inspecao da ORIGEM acima e so recusa rapida: um link plantado entre ela e a copia entraria no deposito. O que vale e o
            // que foi realmente COPIADO (staging, que ninguem mais conhece) -- inspecionado antes de publicar.
            let copied = try Restore.inspectSource(staging, limit: maxUnverifiedBytes)
            if let link = copied.symlink { throw Refused.containsSymlink(link) }
            if !verified, copied.size == nil { throw Refused.tooLarge(c.source) }
            if verified, let want = c.expectedHash {
                let got = try GitTree.sha(of: staging)   // erro de leitura PROPAGA: nao vira "copia diferente do lock"
                guard got == want else { throw Refused.hashMismatchAfterCopy(expected: want, got: got) }
            }
            // moveItem falha se o destino apareceu entre a checagem e agora: nunca sobrescreve
            try fm.moveItem(at: staging, to: dest)
        } catch { try? fm.removeItem(at: staging); throw error }
        return dest
    }
}

public extension Database {
    /// Skills que o lock conhece (evidencia `in_lock=1`) e que NAO estao no deposito, com as copias reais encontradas no inventario.
    /// Verificadas primeiro. Somente leitura.
    func restoreCandidates() throws -> [String: [RestoreCandidate]] {
        let prov = try knownProvenance()
        let inDepot = Set(try query("SELECT path FROM skill WHERE tool='agents'").compactMap { r in
            r["path"]?.string.map { URL(fileURLWithPath: $0).lastPathComponent } })
        var out: [String: [RestoreCandidate]] = [:]
        // a mesma consulta para todo nome: uma vez so (antes rodava por skill perdida, O(perdidas x linhas) -- revisao 11)
        let rows = try query("SELECT path, real_path, tool, local_hash FROM skill WHERE real_path IS NOT NULL AND tool <> 'agents'")
        // pasta real (nao atalho) na raiz GLOBAL de uma ferramenta, e nomes com atalho quebrado (prova de que viviam no deposito)
        let globalReal = Set(try query("SELECT path FROM exposure WHERE scope='global' AND mode <> 'symlink' AND tool <> 'agents' AND kind='pure' AND real_path IS NOT NULL")
            .compactMap { $0["path"]?.string })
        let proof = Set(try query("SELECT DISTINCT target_dir FROM exposure WHERE real_path IS NULL").compactMap { $0["target_dir"]?.string })
        // Entrada do lock so com hash (sem `source`) tambem e candidata: iterar a UNIAO das chaves.
        let equivalents = try lockHashEquivalents()
        for name in Set(prov.origins.keys).union(prov.hashes.keys).sorted() where !inDepot.contains(name) && Restore.safeName(name) {
            // o que a copia LOCAL deve dar: o hash do lock ou, se provado, a arvore equivalente (commit / sem metadata.json)
            let want = prov.hashes[name].map { equivalents[$0.lowercased()] ?? $0 }
            let cands: [RestoreCandidate] = rows.compactMap { r in
                guard let p = r["path"]?.string, let rp = r["real_path"]?.string else { return nil }
                let local = r["local_hash"]?.string
                // Casa por nome da pasta OU pelo hash do lock: `~/.codex/bar` que e, de fato, a skill perdida `foo` (conteudo identico)
                // tambem e candidata. A prova e o hash; o destino continua sendo o nome do lock.
                guard URL(fileURLWithPath: p).lastPathComponent == name || (want != nil && local == want) else { return nil }
                var c = RestoreCandidate(name: name, source: rp, tool: r["tool"]?.string ?? "?", verified: want != nil && local == want,
                                         expectedHash: want, localHash: local)
                c.outsideDepot = globalReal.contains(p) && URL(fileURLWithPath: p).lastPathComponent == name && !proof.contains(name)
                return c
            }
            if !cands.isEmpty { out[name] = cands.sorted { ($0.verified ? 0 : 1, $0.source) < ($1.verified ? 0 : 1, $1.source) } }   // ordem estavel
        }
        return out
    }

    /// Restaura E registra no historico duravel (sucesso ou falha). Esta e a porta que a UI usa.
    @discardableResult
    func restore(_ c: RestoreCandidate, depot: URL, allowUnverified: Bool = false) throws -> URL {
        let dest: URL
        do { dest = try Restore.apply(c, depot: depot, allowUnverified: allowUnverified) }
        catch {
            do { try recordRecovery(kind: "restore", skill: c.name, source: c.source, evidence: c.expectedHash, result: "refused", error: "\(error)") }
            catch let h { throw HistoryNotRecorded(done: "restauração recusada (\(error))", underlying: h) }
            throw error
        }
        // A copia JA aconteceu: falha ao registrar nao pode virar "restauracao falhou" (o usuario tentaria de novo e daria `exists`).
        do { try recordRecovery(kind: "restore", skill: c.name, source: c.source, dest: dest.path, evidence: c.expectedHash, after: c.verified ? "verified" : "unverified-confirmed", result: "ok") }
        catch { throw HistoryNotRecorded(done: "“\(c.name)” restaurada em \(dest.path)", underlying: error) }
        return dest
    }

    // MARK: Diario dos links aplicados (sobrevive ao app: desfazer depois de um crash)
    func recordLinkResult(_ applied: [LinkStep], batch: String? = nil) throws {
        for s in applied {
            try recordRecovery(kind: "link-\(s.kind.rawValue)", skill: URL(fileURLWithPath: s.path).lastPathComponent, source: s.expectedOld, dest: s.target, evidence: s.path, result: "applied", batch: batch)
        }
    }

    /// Historico dos links aplicados numa transacao; se nao grava, desfaz os links AGORA (sem registro o "Desfazer ultimo" nao os acharia).
    func recordLinksOrUndo(_ applied: [LinkStep], batch: String, allowed: [Root], depot: URL) throws {
        do { try transaction { try recordLinkResult(applied, batch: batch) } }
        catch {
            let u = LinkOps.undo(applied, allowed: allowed, depot: depot)
            throw DBError.sql("histórico não gravado (\(error)); atalhos desfeitos: \(u.applied.count) de \(applied.count)")
        }
    }

    /// Passos de link ainda desfazíveis, na ordem em que foram aplicados.
    func undoableLinkSteps() throws -> [(id: Int64, step: LinkStep)] {
        try query("SELECT id, kind, source_path, dest_path, evidence FROM recovery_history WHERE kind LIKE 'link-%' AND result='applied' ORDER BY id").compactMap { r in
            guard let id = r["id"]?.int, let k = r["kind"]?.string, let kind = LinkStep.Kind(rawValue: String(k.dropFirst(5))), let path = r["evidence"]?.string else { return nil }
            return (id, LinkStep(kind: kind, path: path, target: r["dest_path"]?.string, expectedOld: r["source_path"]?.string))
        }
    }

    func markLinkSteps(_ ids: [Int64], result: String) throws {
        // `ts` acompanha a mudanca: o aviso "saiu por fora" (ExposureGone) so confia no que o app fez DESDE o scan anterior; um desfazer
        // com a hora de quando o atalho foi criado parecia antigo e a retirada do proprio app virava aviso (Gemini, 19/10).
        let now = isoStamp()
        for id in ids { try exec("UPDATE recovery_history SET result=?, ts=? WHERE id=?", [.text(result), .text(now), .int(id)]) }
    }
}
