import Foundation
import Testing
@testable import SkillCore

/// Lixo do app: pendente = movido e nao devolvido; devolver so de dentro do lixo, para pasta conhecida e livre.
@Test func appTrashPendingAndGuardedRestore() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("at-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    let tool = base.appendingPathComponent("tool/skills"), trash = base.appendingPathComponent("trash")
    try fm.createDirectory(at: tool.appendingPathComponent("s"), withIntermediateDirectories: true)
    _ = try AppTrash.move(tool.appendingPathComponent("s"), reason: "teste", root: trash)
    let p = try AppTrash.pending(root: trash)
    #expect(p.count == 1 && p[0].from == tool.appendingPathComponent("s").path)

    #expect(throws: AppTrash.RestoreRefused.destinationNotAllowed) { try AppTrash.restore(p[0], allowed: [], root: trash) }
    try fm.createDirectory(at: tool.appendingPathComponent("s"), withIntermediateDirectories: true)   // lugar ocupado
    #expect(throws: AppTrash.RestoreRefused.occupied) { try AppTrash.restore(p[0], allowed: [Root(tool: "x", url: tool)], root: trash) }
    try fm.removeItem(at: tool.appendingPathComponent("s"))
    try AppTrash.restore(p[0], allowed: [Root(tool: "x", url: tool)], root: trash)
    #expect(try AppTrash.pending(root: trash).isEmpty && fm.fileExists(atPath: tool.appendingPathComponent("s").path))
}

/// Caca de 15/10: (A3) a pasta da ferramenta virou atalho para a pasta global depois de tirada -> devolver criaria uma skill fora
/// do lock la dentro: recusa. (A4) linha do diario cortada no meio de um "ó" nao torna o diario inteiro ilegivel.
@Test func appTrashRefusesRestoreIntoDepotAndSurvivesTornUTF8Line() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("at2-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    let depot = base.appendingPathComponent("depot"), tool = base.appendingPathComponent("tool/skills"), trash = base.appendingPathComponent("trash")
    try fm.createDirectory(at: depot, withIntermediateDirectories: true)
    try fm.createDirectory(at: tool.appendingPathComponent("s"), withIntermediateDirectories: true)
    _ = try AppTrash.move(tool.appendingPathComponent("s"), reason: "cópia", root: trash)
    try fm.removeItem(at: tool); try fm.createSymbolicLink(at: tool, withDestinationURL: depot)
    let p = try AppTrash.pending(root: trash)
    #expect(throws: AppTrash.RestoreRefused.insideDepot) { try AppTrash.restore(p[0], allowed: [Root(tool: "x", url: tool)], root: trash, depot: depot) }
    #expect(!fm.fileExists(atPath: depot.appendingPathComponent("s").path))
    let j = trash.appendingPathComponent("journal.jsonl"), good = try Data(contentsOf: j)
    try (good + Array("{\"at\":\"x\",\"op\":\"move\",\"from\":\"a\",\"to\":\"b\",\"reason\":\"c".utf8) + [0xC3]).write(to: j)
    #expect(try AppTrash.entries(root: trash).count == 1)
}
