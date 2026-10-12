import Foundation

/// Timestamp ISO-8601 seguro para nome de arquivo (sem ':'), ex.: 2026-10-12T13-45-02Z
public func isoStamp(_ d: Date = Date()) -> String {
    ISO8601DateFormatter().string(from: d).replacingOccurrences(of: ":", with: "-")
}

/// Backups com timestamp ISO. Regra de ouro: TODA escrita em arquivo de terceiros passa por `safeEdit`.
public struct Backup: Sendable {
    public enum BackupError: Error { case changedDuringEdit(String), missing(String) }

    public let root: URL          // ex.: ~/Library/Application Support/SkillManager/backups
    public let keep: Int          // quantidade maxima mantida (>= 1: com 0 o proprio backup recem-feito seria podado)
    public let interval: TimeInterval // minimo entre backups automaticos (configuravel, padrao 24h)

    public init(root: URL, keep: Int = 30, interval: TimeInterval = 86_400) {
        self.root = root; self.keep = max(1, keep); self.interval = interval
    }

    /// Copia `files` (ex.: lock do npx skills, configs principais de outras ferramentas) para uma pasta datada.
    /// Preserva o caminho relativo ao HOME para permitir restore exato. Grava os BYTES do destino (segue symlink),
    /// em pasta temporaria + rename: nunca fica snapshot parcial, e dois snapshots no mesmo segundo nao colidem.
    @discardableResult
    public func snapshot(_ files: [URL], reason: String, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let safeReason = String(reason.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" })
        let tmp = root.appendingPathComponent(".tmp-\(UUID().uuidString)")
        let final = root.appendingPathComponent("\(isoStamp(now))_\(safeReason)-\(UUID().uuidString.prefix(6))")
        do {
            // Arquivo pedido e ausente = falha explicita; snapshot "vazio" parece backup mas nao recupera nada.
            if let missing = files.first(where: { !fm.fileExists(atPath: $0.path) }) { throw BackupError.missing(missing.path) }
            if files.isEmpty { throw BackupError.missing("(nenhum arquivo)") }
            for f in files {
                let rel = f.path.hasPrefix(home) ? String(f.path.dropFirst(home.count + 1)) : f.lastPathComponent
                let dest = tmp.appendingPathComponent(rel)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? f.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { try fm.copyItem(at: f, to: dest) }
                else { try Data(contentsOf: f).write(to: dest) }
            }
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try fm.moveItem(at: tmp, to: final)
        } catch { try? fm.removeItem(at: tmp); throw error }
        try prune(keeping: final)
        return final
    }

    /// Backup diario: so cria se o mais recente for mais velho que `interval`.
    public func dailyIfDue(_ files: [URL], now: Date = Date()) throws -> URL? {
        if let last = try list().last, now.timeIntervalSince(last.date) < interval { return nil }
        return try snapshot(files, reason: "auto", now: now)
    }

    /// Edita `file` com seguranca: backup ISO antes; recusa gravar se o arquivo mudou durante a edicao
    /// (outro processo, ex.: `npx skills`); escrita atomica depois.
    /// ponytail: ainda ha janela minima entre a checagem e o rename; fechar com flock se virar problema real.
    public func safeEdit(_ file: URL, reason: String = "edit", _ transform: (Data) throws -> Data) throws {
        let old = try Data(contentsOf: file)
        try snapshot([file], reason: reason)
        let new = try transform(old)
        guard try Data(contentsOf: file) == old else { throw BackupError.changedDuringEdit(file.path) }
        try new.write(to: file, options: .atomic)
    }

    public func list() throws -> [(url: URL, date: Date)] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        let f = ISO8601DateFormatter()
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { u -> (URL, Date)? in
                // "2026-10-12T13-45-02Z_auto-ab12cd" -> data; ignora ".tmp-*"
                guard !u.lastPathComponent.hasPrefix(".") else { return nil }
                let stamp = String(u.lastPathComponent.split(separator: "_").first ?? "")
                guard let t = stamp.firstIndex(of: "T") else { return nil }
                let fixed = stamp[..<t] + "T" + stamp[stamp.index(after: t)...].replacingOccurrences(of: "-", with: ":")
                return f.date(from: fixed).map { (u, $0) }
            }
            .sorted { $0.1 < $1.1 }
    }

    /// Poda os mais antigos alem de `keep`, mas NUNCA o snapshot recem-criado (timestamps iguais deixam a ordem ambigua).
    private func prune(keeping current: URL) throws {
        for old in try list().dropLast(keep) where old.url.lastPathComponent != current.lastPathComponent {
            try FileManager.default.removeItem(at: old.url)
        }
    }
}
