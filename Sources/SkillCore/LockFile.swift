import Foundation

/// Le/escreve o `~/.agents/.skill-lock.json` do `npx skills` SEM perder campos desconhecidos
/// (trabalha em JSON generico, nao em structs fechadas) e sempre com backup ISO antes.
/// O lock e tratado como ENTRADA NAO CONFIAVEL: tamanho, tipo de arquivo, chaves e campos sao validados antes de
/// virarem evidencia (o que o app persiste hoje e a base de restauracao amanha).
public struct LockFile: Sendable {
    public let url: URL          // ~/.agents/.skill-lock.json
    public let skillsDir: URL    // ~/.agents/skills (diretorio canonico do npx skills)

    /// Limite de leitura: lock legitimo tem poucos KB; acima disso e lixo/hostil (evita OOM no scan).
    static let maxBytes = 32 * 1024 * 1024
    static let maxEntryBytes = 64 * 1024
    static let maxKeyLength = 128

    public init(url: URL, skillsDir: URL) { self.url = url; self.skillsDir = skillsDir }

    /// Espelha `getSkillLockPath()` do vercel-labs/skills: `$XDG_STATE_HOME/skills/.skill-lock.json`
    /// se a variavel existir, senao `~/.agents/.skill-lock.json`. O deposito de skills continua em `~/.agents/skills`.
    public static func standard(env: [String: String] = ProcessInfo.processInfo.environment) -> LockFile {
        let h = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agents")
        let lock = env["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            .map { $0.appendingPathComponent("skills/.skill-lock.json") } ?? h.appendingPathComponent(".skill-lock.json")
        return LockFile(url: lock, skillsDir: h.appendingPathComponent("skills"))
    }

    public enum Integrity: Equatable, Sendable {
        case ok(count: Int)
        case missing
        case unreadable         // existe mas nao abre (permissao/IO): diferente de corrompido
        case invalid            // JSON ruim/gigante/nao-regular, sem "skills", chave ou entrada invalida: o npx skills trataria como VAZIO
        case oldVersion(Int)    // version < 3: o npx skills zera
        case newerVersion(Int)  // version > 3: CLI mais novo que este app; tratar como nao-ok ate suportarmos
        case shrunk(from: Int, to: Int) // perdeu >50% das entradas desde a ultima baseline aceita
    }

    public enum LockError: Error, Equatable {
        /// Maioria das entradas sem pasta = deposito perdido/indisponivel (incidente), NAO drift. O lock e o dado de recuperacao.
        case massLoss(orphans: Int, of: Int)
        case malformedEntry(String)  // chave/entrada invalida: nunca devolver "vazio" no lugar
        case tooLarge
        case notRegularFile          // ex.: symlink para /dev/urandom
        case notOk                   // operacao de escrita recusada: o lock nao esta .ok
    }

    /// Resultado de UMA leitura do arquivo: integridade + (se `.ok`) tudo derivado dos MESMOS bytes.
    public struct Inspection: Sendable {
        public let integrity: Integrity
        public let snapshot: Snapshot?
        public let origins: [String: String]
        public let hashes: [String: String]
    }

    /// Foto do lock para o banco: entradas como JSON canonico (chaves ordenadas), preservando campos desconhecidos.
    public struct Snapshot: Sendable { public let version: Int; public let entries: [String: String] }

    /// Leitura unica e validada. Guard anti-incidente: rode ANTES de qualquer `npx skills add/update/remove`;
    /// se `integrity != .ok`, nao rodar e restaurar backup. Origem, hash, evidencia e contagem saem dos mesmos bytes.
    public func inspect(previousCount: Int? = nil) -> Inspection {
        func bad(_ i: Integrity) -> Inspection { Inspection(integrity: i, snapshot: nil, origins: [:], hashes: [:]) }
        guard FileManager.default.fileExists(atPath: url.path) else { return bad(.missing) }
        let data: Data
        do { data = try readData() }
        catch let e as LockError { _ = e; return bad(.invalid) }          // gigante / nao-regular
        catch { return bad(.unreadable) }                                 // permissao/IO: NAO e "lock corrompido" (nao restaurar backup por cima)
        return Self.inspect(data, previousCount: previousCount)
    }

    /// Mesma analise sobre BYTES ja lidos (usada tambem para validar o que o backup copiou).
    static func inspect(_ data: Data, previousCount: Int? = nil) -> Inspection {
        func bad(_ i: Integrity) -> Inspection { Inspection(integrity: i, snapshot: nil, origins: [:], hashes: [:]) }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let raw = root["skills"] as? [String: Any], let v = root["version"] as? Int else { return bad(.invalid) }
        // Versao ANTES das entradas: um lock v4 com entradas que nao entendemos e `newerVersion`, nao "corrompido".
        if v < 3 { return bad(.oldVersion(v)) }
        if v > 3 { return bad(.newerVersion(v)) }
        guard let entries = try? Self.validate(raw) else { return bad(.invalid) }
        // Perdeu >50% (baseline >= 4) OU esvaziou por completo (qualquer baseline > 0): nunca vira evidencia nova.
        if let p = previousCount, (p >= 4 && entries.count * 2 < p) || (p > 0 && entries.isEmpty) { return bad(.shrunk(from: p, to: entries.count)) }
        guard let enc = try? entries.mapValues({ String(decoding: try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self) })
        else { return bad(.invalid) }
        // Valor vazio ou so de espacos conta como AUSENTE (a evidencia anterior preenche a lacuna).
        func field(_ k: String) -> [String: String] {
            entries.compactMapValues { e in
                guard let s = (e[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
                return s
            }
        }
        return Inspection(integrity: .ok(count: entries.count), snapshot: Snapshot(version: v, entries: enc),
                          origins: field("source"), hashes: field("skillFolderHash"))
    }

    public func integrity(previousCount: Int? = nil) -> Integrity { inspect(previousCount: previousCount).integrity }

    /// Os bytes formam um lock `.ok`? (validacao do que o backup acabou de copiar: um lock lido no meio de uma escrita nao atomica
    /// do `npx skills` nao pode virar o "ultimo backup bom").
    public static func isValidLock(_ data: Data) -> Bool { if case .ok = inspect(data).integrity { return true } else { return false } }

    public struct Drift: Equatable, Sendable {
        /// No lock, mas sem pasta: o `npx skills` pensa que esta instalado/rastreado. Corrige = remover do lock (com aprovacao).
        public var orphanEntries: [String]
        /// Pasta sem entrada no lock: skill nao gerenciada (so informativo; nao mexemos).
        public var unmanaged: [String]
        /// No lock, fora do deposito, mas com pasta REAL na raiz de uma ferramenta: o `skills` instala assim quando ha um destino
        /// so (ex.: `-a claude-code`). Instalada, NAO orfa: nunca se poda.
        public var elsewhere: [String] = []
    }

    /// Pasta real (nao atalho) `<root>/<name>` em alguma das raizes. Ilegivel (permissao, E/S) NAO e "ausente": conta como presente,
    /// senao uma raiz sem permissao fazia a skill virar orfa (invariante 3b). So ENOENT/ENOTDIR significam "nao existe".
    static func realDir(_ name: String, in roots: [URL]) -> Bool {
        roots.contains { r in
            var st = stat()
            if lstat(r.appendingPathComponent(name).path, &st) == 0 { return (st.st_mode & S_IFMT) == S_IFDIR }
            return errno != ENOENT && errno != ENOTDIR
        }
    }

    /// Le o arquivo seguindo symlink, exigindo arquivo REGULAR e tamanho limitado.
    func readData() throws -> Data {
        let target = url.resolvingSymlinksInPath()
        let attrs = try FileManager.default.attributesOfItem(atPath: target.path)
        guard (attrs[.type] as? FileAttributeType) == .typeRegular else { throw LockError.notRegularFile }
        guard (attrs[.size] as? Int ?? 0) <= Self.maxBytes else { throw LockError.tooLarge }
        return try Data(contentsOf: target)
    }

    func load() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: readData()) as? [String: Any] ?? [:]
    }

    /// Valida chaves e entradas. LANCA em vez de devolver "vazio": vazio zeraria origens e envenenaria a evidencia.
    /// Chave: 1...128 chars, sem NUL nem "/". Entrada: objeto <= 64 KB; `source`/`skillFolderHash`, se presentes, strings.
    static func validate(_ raw: [String: Any]) throws -> [String: [String: Any]] {
        /// Campo textual do lock: string curta, sem caracteres de controle (vai para UI/log e, no futuro, para comandos).
        func clean(_ v: Any?, max: Int) -> Bool {
            guard let v else { return true }
            guard let s = v as? String, s.count <= max else { return false }
            return !s.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }
        var out: [String: [String: Any]] = [:]
        for (k, v) in raw {
            guard !k.isEmpty, k.count <= maxKeyLength, !k.contains("\0"), !k.contains("/"), k != ".", k != "..",
                  // controle E formato (U+202E inverte o texto, U+200B some): nome falso/indistinguivel na tela (caca de 15/10)
                  !k.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }),
                  let d = v as? [String: Any],
                  clean(d["source"], max: 512), clean(d["skillFolderHash"], max: 128),
                  clean(d["sourceUrl"], max: 1024), clean(d["skillPath"], max: 1024),
                  let bytes = try? JSONSerialization.data(withJSONObject: d), bytes.count <= maxEntryBytes
            else { throw LockError.malformedEntry(k) }
            out[k] = d
        }
        return out
    }

    /// Lanca se `skills` nao for um objeto: `{"skills":[...]}` nao pode virar "lock vazio" (zeraria evidencia e baseline).
    public func entries() throws -> [String: [String: Any]] {
        guard let raw = try load()["skills"] as? [String: Any] else { throw LockError.malformedEntry("skills") }
        return try Self.validate(raw)
    }

    /// Passa pelas MESMAS checagens de `inspect` (versao, forma, entradas): nunca persiste evidencia de lock v2/v4/invalido.
    public func snapshot() throws -> Snapshot {
        let i = inspect()
        guard let s = i.snapshot else { throw LockError.malformedEntry("integridade: \(i.integrity)") }
        return s
    }

    /// Remedio do `GuardedRun.Report.suspect`: devolve o lock a partir de um snapshot do `Backup`. Valida os bytes do snapshot, faz
    /// backup do estado atual (restaurar tambem e reversivel) e grava atomico preservando o modo do arquivo.
    /// `allowUnverified`: so para backup ANTIGO sem manifesto, e so depois de o usuario confirmar que sabe que nao ha prova de integridade.
    /// Manifesto presente que nao confere, ou ilegivel, NUNCA restaura (nem com `allowUnverified`).
    public func restore(from snapshot: URL, backup: Backup, allowUnverified: Bool = false) throws {
        let fm = FileManager.default
        let name = url.lastPathComponent
        // O snapshot guarda por caminho relativo ao HOME, ou `_outside/<i>-<nome>` para arquivos fora dele.
        let matches = try fm.subpathsOfDirectory(atPath: snapshot.path).filter {
            ($0 as NSString).lastPathComponent == name || ($0.hasPrefix("_outside/") && ($0 as NSString).lastPathComponent.hasSuffix("-" + name)) }
        guard matches.count == 1, let rel = matches.first else { throw Backup.BackupError.missing(snapshot.path) }   // ausente OU ambiguo
        // Manifesto que nao confere (alterado/faltando/sobrando) ou ilegivel: backup suspeito, recusa.
        let check = backup.verify(snapshot)
        if check.manifestCorrupt || (check.hasManifest && !check.isOK) { throw Backup.BackupError.invalidContent("\(snapshot.path): \(check.summary)") }
        if !check.hasManifest, !allowUnverified { throw Backup.BackupError.invalidContent("\(snapshot.path): \(check.summary)") }
        // Arquivo REGULAR dentro do snapshot: um symlink (para fora) seria lido como se fosse parte do backup.
        let src = snapshot.appendingPathComponent(rel)
        guard (try fm.attributesOfItem(atPath: src.path))[.type] as? FileAttributeType == .typeRegular else { throw Backup.BackupError.invalidContent("\(rel): nao e arquivo regular") }
        let bytes = try Data(contentsOf: src)
        guard Self.isValidLock(bytes) else { throw Backup.BackupError.invalidContent(snapshot.path) }
        if fm.fileExists(atPath: url.path) { try backup.safeEdit(url, reason: "pre-restore") { _ in bytes } }
        else {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Backup.publishNew(bytes, at: url)       // se um lock apareceu entre a checagem e a escrita, FALHA em vez de sobrescrever
        }
    }

    /// Erro de IO no deposito PROPAGA: deposito ilegivel nao e deposito vazio. So DIRETORIOS contam como skills.
    /// `toolRoots`: raizes globais das ferramentas (`Harnesses.roots`), onde o `skills` grava quando ha um destino so.
    public func drift(toolRoots: [URL] = []) throws -> Drift {
        let fm = FileManager.default
        let locked = Set(try entries().keys)
        let onDisk = Set(try fm.contentsOfDirectory(atPath: skillsDir.path).filter { name in
            var isDir: ObjCBool = false
            // pasta oculta so conta se o lock a conhece (ex.: `.clawness`); outras ocultas (staging, .git) nao sao skills
            return (!name.hasPrefix(".") || locked.contains(name)) && fm.fileExists(atPath: skillsDir.appendingPathComponent(name).path, isDirectory: &isDir) && isDir.boolValue
        })
        let missing = locked.subtracting(onDisk)
        let elsewhere = missing.filter { Self.realDir($0, in: toolRoots) }
        return Drift(orphanEntries: missing.subtracting(elsewhere).sorted(), unmanaged: onDisk.subtracting(locked).sorted(), elsewhere: elsewhere.sorted())
    }

    /// Remove do lock SOMENTE as entradas orfas que o usuario aprovou (politica: nunca podar so porque a pasta sumiu).
    /// Retorna o que foi removido. Backup automatico via `Backup.safeEdit`; as ausencias sao REVALIDADAS no momento da
    /// escrita (uma reinstalacao concorrente nao tem a entrada nova removida).
    /// Recusa (`massLoss`) quando as aprovadas sao >50% do lock (ou 100% de qualquer lock): restaurar, nao podar.
    /// `allowMassLoss` e para o caso em que o usuario confirmou conscientemente (UI com aviso explicito).
    @discardableResult
    public func repairOrphans(approved: Set<String>, backup: Backup, allowMassLoss: Bool = false, toolRoots: [URL] = []) throws -> [String] {
        // So edita um lock que o guard considera .ok (nunca um v4 que o app nao entende, nem um lock rasgado).
        guard case .ok = inspect().integrity else { throw LockError.notOk }
        let total = try entries().count
        let candidates = try drift(toolRoots: toolRoots).orphanEntries.filter(approved.contains)
        guard !candidates.isEmpty else { return [] }
        if !allowMassLoss, candidates.count == total || (total >= 4 && candidates.count * 2 > total) {
            throw LockError.massLoss(orphans: candidates.count, of: total)
        }
        var removed: [String] = []
        try backup.safeEdit(url, reason: "lock-repair", validate: Self.isValidLock) { data in
            // Lock mudou no meio (escrita nao atomica do npx skills)? NUNCA grava um lock "vazio" por cima.
            guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var skills = root["skills"] as? [String: Any] else { throw LockError.malformedEntry("skills") }
            // revalida a ausencia como `drift()`: so um DIRETORIO conta como "a skill voltou" (um arquivo solto com o nome nao trava a poda)
            removed = candidates.filter { !LinkOps.isDirectory(skillsDir.appendingPathComponent($0)) && !Self.realDir($0, in: toolRoots) }
            removed.forEach { skills.removeValue(forKey: $0) }
            root["skills"] = skills
            let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            guard Self.isValidLock(out) else { throw LockError.malformedEntry("resultado") }   // nunca publica um lock que o proprio guard recusaria
            return out
        }
        return removed
    }
}
