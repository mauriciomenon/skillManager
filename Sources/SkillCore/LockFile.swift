import Foundation

/// Le/escreve o `~/.agents/.skill-lock.json` do `npx skills` SEM perder campos desconhecidos
/// (trabalha em JSON generico, nao em structs fechadas) e sempre com backup ISO antes.
public struct LockFile: Sendable {
    public let url: URL          // ~/.agents/.skill-lock.json
    public let skillsDir: URL    // ~/.agents/skills (diretorio canonico do npx skills)

    public init(url: URL, skillsDir: URL) { self.url = url; self.skillsDir = skillsDir }

    public static var standard: LockFile {
        let h = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agents")
        return LockFile(url: h.appendingPathComponent(".skill-lock.json"), skillsDir: h.appendingPathComponent("skills"))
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

    public func entries() throws -> [String: [String: Any]] {
        (try load()["skills"] as? [String: [String: Any]]) ?? [:]
    }

    public func drift() throws -> Drift {
        let fm = FileManager.default
        let locked = Set(try entries().keys)
        let onDisk = Set((try? fm.contentsOfDirectory(atPath: skillsDir.path))?.filter { !$0.hasPrefix(".") } ?? [])
        return Drift(orphanEntries: locked.subtracting(onDisk).sorted(), unmanaged: onDisk.subtracting(locked).sorted())
    }

    /// Remove do lock as entradas orfas. Retorna o que foi removido. Backup automatico via `Backup.safeEdit`.
    @discardableResult
    public func repairOrphans(backup: Backup) throws -> [String] {
        let orphans = try drift().orphanEntries
        guard !orphans.isEmpty else { return [] }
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
