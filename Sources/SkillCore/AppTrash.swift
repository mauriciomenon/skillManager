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

    /// Devolve `dest` para `from` se o lugar de origem continua livre (nunca sobrescreve) e NAO cai dentro da pasta global: a pasta
    /// da ferramenta pode ter virado atalho para `~/.agents/skills` depois de tirada; devolver criaria ali uma skill fora do lock,
    /// vista por todas as ferramentas (caca de 15/10). Porta unica de "Devolver" e do "Desfazer ultimo".
    public static func restore(from: String, dest: String, root: URL = root, depot: URL = LockFile.standard().skillsDir) throws {
        let fm = FileManager.default
        let parent = URL(fileURLWithPath: from).deletingLastPathComponent().resolvingSymlinksInPath().path
        let d = depot.resolvingSymlinksInPath().path
        guard parent != d, !parent.hasPrefix(d + "/") else { throw RestoreRefused.insideDepot }
        guard (try? fm.attributesOfItem(atPath: from)) == nil else { throw CocoaError(.fileWriteFileExists) }
        try fm.moveItem(atPath: dest, toPath: from)
        try journal(Entry(at: isoStamp(), op: "restore", from: dest, to: from, reason: "desfazer"), root: root)
    }

    /// O que AINDA esta no lixo: movimentos sem devolucao registrada cuja pasta continua la (mais novos primeiro).
    public static func pending(root: URL = root) throws -> [Entry] {
        let all = try entries(root: root)
        let back = Set(all.filter { $0.op == "restore" }.map(\.from))   // restore grava from = onde estava no lixo
        return all.filter { $0.op == "move" && !back.contains($0.to) && FileManager.default.fileExists(atPath: $0.to) }.reversed()
    }

    public enum RestoreRefused: Error, Equatable, LocalizedError {
        case notInTrash, destinationNotAllowed, occupied, insideDepot
        public var errorDescription: String? {
            switch self {
            case .notInTrash: "o item não está no lixo do app"
            case .destinationNotAllowed: "o lugar de origem não é uma pasta de skills conhecida"
            case .occupied: "o lugar de origem está ocupado (o app nunca sobrescreve)"
            case .insideDepot: "o lugar de origem agora fica dentro da pasta global (~/.agents/skills): devolver criaria uma skill fora do lock"
            }
        }
    }
    /// Devolve um item do diario. O diario e um arquivo em disco: so devolve de DENTRO deste lixo e para uma pasta de skills conhecida
    /// (`allowed`), e nunca sobrescreve (lugar ocupado, ex.: virou atalho -> use o "Desfazer ultimo").
    public static func restore(_ e: Entry, allowed: [Root], root: URL = root, depot: URL = LockFile.standard().skillsDir) throws {
        guard contains(e.to, root: root) else { throw RestoreRefused.notInTrash }
        guard LinkOps.inside(e.from, allowed) else { throw RestoreRefused.destinationNotAllowed }
        // lstat: so "nao existe" (ENOENT) conta como livre; permissao/IO NAO vira "livre"
        var st = stat()
        if lstat(e.from, &st) == 0 { throw RestoreRefused.occupied }
        guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try restore(from: e.from, dest: e.to, root: root, depot: depot)
    }

    /// `path` esta DENTRO deste lixo (resolvendo atalhos)?
    public static func contains(_ path: String, root: URL = root) -> Bool {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
    }

    public static func entries(root: URL = root) throws -> [Entry] {
        let f = root.appendingPathComponent("journal.jsonl")
        guard FileManager.default.fileExists(atPath: f.path) else { return [] }
        // POR LINHA, em bytes: ler o arquivo inteiro como UTF-8 falhava todo se a linha cortada parasse no meio de um "ó" (caca de 15/10)
        let lines = try Data(contentsOf: f).split(separator: 10)
        // Linha rasgada = append interrompido; `move` devolve a pasta quando o diario nao grava inteiro, entao ela nao aponta para
        // nada no lixo: pula so ela (as outras valem). Nenhuma linha legivel = erro (ilegivel != vazio).
        let ok = lines.compactMap { try? JSONDecoder().decode(Entry.self, from: Data($0)) }
        if ok.isEmpty, let first = lines.first { _ = try JSONDecoder().decode(Entry.self, from: Data(first)) }
        return ok
    }

    static func journal(_ e: Entry, root: URL) throws {
        let f = root.appendingPathComponent("journal.jsonl")
        var line = Data((String(decoding: try JSONEncoder().encode(e), as: UTF8.self) + "\n").utf8)
        if !FileManager.default.fileExists(atPath: f.path) { try Backup.createNew(f, line); return }
        // linha anterior rasgada (sem "\n"): comeca numa linha nova para nao colar nela
        let h = try FileHandle(forReadingFrom: f)
        defer { try? h.close() }
        if try h.seekToEnd() > 0 { try h.seek(toOffset: h.offsetInFile - 1); if try h.read(upToCount: 1) != Data("\n".utf8) { line.insert(10, at: 0) } }
        // O_APPEND + UM write: o kernel posiciona no fim a cada escrita, entao duas escritas concorrentes (Devolver x Tirar) nao se
        // intercalam numa linha (antes seekToEnd + write em dois passos podia misturar)
        let fd = open(f.path, O_WRONLY | O_APPEND)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        let n = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard n == line.count else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
