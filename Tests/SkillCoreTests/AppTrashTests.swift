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
