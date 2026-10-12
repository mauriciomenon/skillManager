import Foundation

/// Le/escreve o `~/.agents/.skill-lock.json` do `npx skills` SEM perder campos desconhecidos
/// (trabalha em JSON generico, nao em structs fechadas) e sempre com backup ISO antes.
public struct LockFile: Sendable {
    public let url: URL          // ~/.agents/.skill-lock.json
    public let skillsDir: URL    // ~/.agents/skills (diretorio canonico do npx skills)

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
        case invalid            // JSON ilegivel ou sem "skills": o npx skills trataria como lock VAZIO
        case oldVersion(Int)    // version < 3: o npx skills zera
        case newerVersion(Int)  // version > 3: CLI mais novo que este app; tratar como nao-ok ate suportarmos
        case shrunk(from: Int, to: Int) // perdeu >50% das entradas desde a ultima checagem
    }

    /// Guard anti-incidente: roda ANTES de qualquer `npx skills add/update/remove`. Se != .ok, nao rodar e restaurar backup.
    public func integrity(previousCount: Int? = nil) -> Integrity {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let root = try? load(), let skills = root["skills"] as? [String: Any], let v = root["version"] as? Int else { return .invalid }
        if v < 3 { return .oldVersion(v) }
        if v > 3 { return .newerVersion(v) } // formato desconhecido: nao validamos entradas que nao entendemos
        if let p = previousCount, p >= 4, skills.count * 2 < p { return .shrunk(from: p, to: skills.count) }
        return .ok(count: skills.count)
    }

    public struct Drift: Equatable, Sendable {
        /// No lock, mas sem pasta: o `npx skills` pensa que esta instalado/rastreado. Corrige = remover do lock.
        public var orphanEntries: [String]
        /// Pasta sem entrada no lock: skill nao gerenciada (so informativo; nao mexemos).
        public var unmanaged: [String]
    }

    func load() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
    }

    /// Foto do lock para o banco: entradas como JSON canonico (chaves ordenadas), preservando campos desconhecidos.
    public struct Snapshot: Sendable { public let version: Int; public let entries: [String: String] }

    public func snapshot() throws -> Snapshot {
        let root = try load()
        let skills = root["skills"] as? [String: Any] ?? [:]
        let enc = try skills.mapValues { String(decoding: try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self) }
        return Snapshot(version: root["version"] as? Int ?? 0, entries: enc)
    }

    public func entries() throws -> [String: [String: Any]] {
        (try load()["skills"] as? [String: [String: Any]]) ?? [:]
    }

    public enum LockError: Error, Equatable {
        /// Maioria das entradas sem pasta = deposito perdido/indisponivel (incidente), NAO drift. O lock e o dado de recuperacao.
        case massLoss(orphans: Int, of: Int)
    }

    /// Erro de IO no deposito PROPAGA: deposito ilegivel nao e deposito vazio.
    public func drift() throws -> Drift {
        let locked = Set(try entries().keys)
        let onDisk = Set(try FileManager.default.contentsOfDirectory(atPath: skillsDir.path).filter { !$0.hasPrefix(".") })
        return Drift(orphanEntries: locked.subtracting(onDisk).sorted(), unmanaged: onDisk.subtracting(locked).sorted())
    }

    /// Remove do lock as entradas orfas. Retorna o que foi removido. Backup automatico via `Backup.safeEdit`.
    /// Recusa (`massLoss`) quando >50% das entradas estao orfas: nesse caso o caminho e RESTAURAR, nao podar.
    @discardableResult
    public func repairOrphans(backup: Backup) throws -> [String] {
        let total = try entries().count
        let orphans = try drift().orphanEntries
        guard !orphans.isEmpty else { return [] }
        if total >= 4, orphans.count * 2 > total { throw LockError.massLoss(orphans: orphans.count, of: total) }
        try backup.safeEdit(url, reason: "lock-repair") { data in
            var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            var skills = root["skills"] as? [String: Any] ?? [:]
            orphans.forEach { skills.removeValue(forKey: $0) }
            root["skills"] = skills
            return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        }
        return orphans
    }
}
