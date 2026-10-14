import Foundation
import Testing
@testable import SkillCore

/// P-6: o rescan le o catalogo, espera outras coisas e so depois publica; um tema gravado nesse meio era apagado da tela pela
/// leitura velha. `stampedCatalog` numera as leituras na ordem do actor: a de numero maior ja ve o tema, e e ela que vale.
@Test func stampedCatalogOrdersReadsSoAnOlderReadCannotHideALaterWrite() async throws {
    let depot = FileManager.default.temporaryDirectory.appendingPathComponent("seq-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: depot) }
    let d = depot.appendingPathComponent("b")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try Data("---\nname: b\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    let db = try Database(path: ":memory:")
    try await db.ingest(SkillScanner.scan([Root(tool: "agents", url: depot)]), origins: [:], hashes: [:])

    let scanRead = try await db.stampedCatalog()          // leitura do rescan (ainda nao publicada)
    try await db.setTheme("b", "gruvbox")                 // usuario grava o tema enquanto isso
    let themeRead = try await db.stampedCatalog()         // leitura que o setTheme publica
    #expect(themeRead.seq > scanRead.seq)                 // publicar so seq maior: a leitura do rescan e descartada
    #expect(scanRead.items.first?.theme == nil && themeRead.items.first?.theme == "gruvbox")
}
