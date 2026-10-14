import Foundation

/// Lixo PROPRIO do app (pedido do usuario em 14/10): pasta tirada de uma ferramenta vai para
/// `~/Library/Application Support/SkillManager/trash/<ISO>-<id>/<nome>`, nao para a Lixeira do macOS (que o usuario esvazia sem pensar e
/// onde o app nao controla o nome). Cada movimento entra no diario `journal.jsonl` (uma linha JSON: quando, de onde, para onde, por que)
/// FORA do banco: apagar `skills.db` nunca perde o caminho de volta, e o diario permite devolver ou reaplicar depois.
public enum AppTrash {
    public static var root: URL { StateBackup.appSupport.appendingPathComponent("trash") }

    public struct Entry: Codable, Sendable, Equatable {
        public let at: String, op: String, from: String, to: String, reason: String
    }

    /// Move `item` (pasta real) para o lixo. Mesmo volume na pratica (HOME): rename atomico; nunca copia-e-apaga em silencio.
    public static func move(_ item: URL, reason: String, root: URL = root) throws -> URL {
        let fm = FileManager.default
        let slot = root.appendingPathComponent("\(isoStamp())-\(UUID().uuidString.prefix(6))")
        try fm.createDirectory(at: slot, withIntermediateDirectories: true)
        let dest = slot.appendingPathComponent(item.lastPathComponent)
        try fm.moveItem(at: item, to: dest)
        do { try journal(Entry(at: isoStamp(), op: "move", from: item.path, to: dest.path, reason: reason), root: root) }
        catch {
            // Sem linha no diario a pasta ficaria no lixo sem caminho de volta: devolve e propaga.
            try fm.moveItem(at: dest, to: item)
            throw error
        }
        return dest
    }

    /// Devolve `dest` para `from` se o lugar de origem continua livre (nunca sobrescreve).
    public static func restore(from: String, dest: String, root: URL = root) throws {
        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: from)) == nil else { throw CocoaError(.fileWriteFileExists) }
        try fm.moveItem(atPath: dest, toPath: from)
        try journal(Entry(at: isoStamp(), op: "restore", from: dest, to: from, reason: "desfazer"), root: root)
    }

    /// `path` esta DENTRO deste lixo (resolvendo atalhos)?
    public static func contains(_ path: String, root: URL = root) -> Bool {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
    }

    public static func entries(root: URL = root) throws -> [Entry] {
        let f = root.appendingPathComponent("journal.jsonl")
        guard FileManager.default.fileExists(atPath: f.path) else { return [] }
        return try String(contentsOf: f, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(Entry.self, from: Data($0.utf8)) }
    }

    static func journal(_ e: Entry, root: URL) throws {
        let f = root.appendingPathComponent("journal.jsonl")
        let line = Data((String(decoding: try JSONEncoder().encode(e), as: UTF8.self) + "\n").utf8)
        if !FileManager.default.fileExists(atPath: f.path) { try Backup.createNew(f, line); return }
        let h = try FileHandle(forWritingTo: f)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: line)
    }
}
