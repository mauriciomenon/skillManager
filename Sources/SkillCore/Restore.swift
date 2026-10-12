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
}

public enum Restore {
    public enum Refused: Error, Equatable {
        case unverifiedNeedsConfirmation, exists(String), hashMismatchAfterCopy(expected: String, got: String?), sourceMissing(String), badName(String)
    }

    /// Valida o nome como UMA pasta (sem separador, sem `..`): ele vira caminho dentro do deposito.
    static func safeName(_ n: String) -> Bool {
        !n.isEmpty && n != "." && n != ".." && !n.contains("/") && !n.contains("\0") && n.count <= 128
    }

    /// Copia `candidate` para `depot/name` via staging na MESMA pasta (rename atomico, mesmo volume). Nunca sobrescreve: se o destino
    /// existir (reinstalacao concorrente), recusa. Candidata verificada e RECHECADA depois de copiar (staging == hash do lock).
    /// Nao verificada exige `allowUnverified` (confirmacao explicita do usuario).
    @discardableResult
    public static func apply(_ c: RestoreCandidate, depot: URL, allowUnverified: Bool = false) throws -> URL {
        let fm = FileManager.default
        guard safeName(c.name) else { throw Refused.badName(c.name) }
        guard c.verified || allowUnverified else { throw Refused.unverifiedNeedsConfirmation }
        guard LinkOps.isDirectory(URL(fileURLWithPath: c.source)) else { throw Refused.sourceMissing(c.source) }
        let dest = depot.appendingPathComponent(c.name)
        if (try? fm.attributesOfItem(atPath: dest.path)) != nil { throw Refused.exists(dest.path) }   // lstat: pega ate link quebrado
        let staging = depot.appendingPathComponent(".restore-\(UUID().uuidString)")
        do {
            try fm.copyItem(at: URL(fileURLWithPath: c.source).resolvingSymlinksInPath(), to: staging)   // clone APFS quando possivel
            if c.verified, let want = c.expectedHash {
                let got = try? GitTree.sha(of: staging)
                guard got == want else { throw Refused.hashMismatchAfterCopy(expected: want, got: got ?? nil) }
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
        for (name, _) in prov.origins where !inDepot.contains(name) && Restore.safeName(name) {
            let want = prov.hashes[name]
            let rows = try query("SELECT path, real_path, tool, local_hash FROM skill WHERE real_path IS NOT NULL AND tool <> 'agents'")
            let cands: [RestoreCandidate] = rows.compactMap { r in
                guard let p = r["path"]?.string, URL(fileURLWithPath: p).lastPathComponent == name, let rp = r["real_path"]?.string else { return nil }
                let local = r["local_hash"]?.string
                return RestoreCandidate(name: name, source: rp, tool: r["tool"]?.string ?? "?", verified: want != nil && local == want,
                                        expectedHash: want, localHash: local)
            }
            if !cands.isEmpty { out[name] = cands.sorted { $0.verified && !$1.verified } }
        }
        return out
    }
}
