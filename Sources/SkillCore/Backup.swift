import Foundation

/// Timestamp ISO-8601 seguro para nome de arquivo (sem ':'), ex.: 2026-10-12T13-45-02Z
public func isoStamp(_ d: Date = Date()) -> String {
    ISO8601DateFormatter().string(from: d).replacingOccurrences(of: ":", with: "-")
}

/// Backups com timestamp ISO. Regra de ouro: TODA escrita em arquivo de terceiros passa por `safeEdit`.
public struct Backup: Sendable {
    public let root: URL          // ex.: ~/Library/Application Support/SkillManager/backups
    public var keep: Int          // quantidade maxima mantida (configuravel)
    public var interval: TimeInterval // minimo entre backups automaticos (configuravel, padrao 24h)

    public init(root: URL, keep: Int = 30, interval: TimeInterval = 86_400) {
        self.root = root; self.keep = keep; self.interval = interval
    }

    /// Copia `files` (ex.: lock do npx skills, configs principais de outras ferramentas) para uma pasta datada.
    /// Preserva o caminho relativo ao HOME para permitir restore exato.
    @discardableResult
    public func snapshot(_ files: [URL], reason: String, now: Date = Date()) throws -> URL {
        let dir = root.appendingPathComponent("\(isoStamp(now))_\(reason)")
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        for f in files where fm.fileExists(atPath: f.path) {
            let rel = f.path.hasPrefix(home) ? String(f.path.dropFirst(home.count + 1)) : f.lastPathComponent
            let dest = dir.appendingPathComponent(rel)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: f, to: dest)
        }
        try prune()
        return dir
    }

    /// Backup diario: so cria se o mais recente for mais velho que `interval`.
    public func dailyIfDue(_ files: [URL], now: Date = Date()) throws -> URL? {
        if let last = try list().last, now.timeIntervalSince(last.date) < interval { return nil }
        return try snapshot(files, reason: "auto", now: now)
    }

    /// Edita `file` com seguranca: backup ISO antes, escrita atomica depois.
    public func safeEdit(_ file: URL, reason: String = "edit", _ transform: (Data) throws -> Data) throws {
        try snapshot([file], reason: reason)
        let new = try transform(Data(contentsOf: file))
        try new.write(to: file, options: .atomic)
    }

    public func list() throws -> [(url: URL, date: Date)] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        let f = ISO8601DateFormatter()
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { u -> (URL, Date)? in
                // "2026-10-12T13-45-02Z_auto" -> data
                let stamp = String(u.lastPathComponent.split(separator: "_").first ?? "")
                guard let t = stamp.firstIndex(of: "T") else { return nil }
                let fixed = stamp[..<t] + "T" + stamp[stamp.index(after: t)...].replacingOccurrences(of: "-", with: ":")
                return f.date(from: fixed).map { (u, $0) }
            }
            .sorted { $0.1 < $1.1 }
    }

    private func prune() throws {
        let all = try list()
        for old in all.dropLast(keep) { try FileManager.default.removeItem(at: old.url) }
    }
}
