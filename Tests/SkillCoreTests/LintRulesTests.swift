import Foundation
import Testing
@testable import SkillCore

/// STATUS 8: limites do lint configuraveis. Sem nada gravado = padrao; fora da faixa e recusado; valor corrompido no banco LANCA
/// (nunca vira limite silencioso); o scan usa os limites passados.
@Test func lintRulesDefaultRoundTripAndRefuseBadValues() async throws {
    let db = try Database(path: ":memory:")
    #expect(try await db.lintRules() == Lint())
    var l = Lint(); l.maxName = 40; l.maxDescription = 800; l.heavyDescription = 200
    try await db.setLintRules(l)
    #expect(try await db.lintRules() == l)

    var bad = l; bad.heavyDescription = 900                      // "longa" acima do limite da descricao
    await #expect(throws: Database.LintRulesError.self) { try await db.setLintRules(bad) }
    #expect(try await db.lintRules() == l)                       // recusado = nada gravado

    try await db.set(Database.lintKeys.name, "abc")             // banco corrompido
    await #expect(throws: Database.LintRulesError.self) { try await db.lintRules() }
}

@Test func scanUsesTheConfiguredLimits() throws {
    let depot = FileManager.default.temporaryDirectory.appendingPathComponent("lr-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: depot) }
    let d = depot.appendingPathComponent("abc")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try Data("---\nname: abc\ndescription: \(String(repeating: "x", count: 50))\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    let roots = [Root(tool: "agents", url: depot)]
    #expect(SkillScanner.scan(roots).first?.issues.isEmpty == true)              // padrao: 50 chars e saudavel
    var strict = Lint(); strict.maxName = 2; strict.heavyDescription = 10
    let codes = Set(SkillScanner.scan(roots, lint: strict).first?.issues.map(\.code) ?? [])
    #expect(codes == ["NAME_TOO_LONG", "HEAVY_DESC"])
}
