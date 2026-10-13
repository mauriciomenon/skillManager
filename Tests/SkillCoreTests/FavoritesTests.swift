import Foundation
import Testing
@testable import SkillCore

@Test func favoriteSurvivesRescanAndGoesIntoStateBackup() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fav-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let depot = dir.appendingPathComponent("agents/skills")
    for n in ["a", "b"] {
        let d = depot.appendingPathComponent(n); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let roots = [Root(tool: "agents", url: depot)]
    let db = try Database(path: ":memory:")
    try await db.ingest(SkillScanner.scan(roots), origins: [:], exposures: SkillScanner.exposures(roots))
    try await db.setFavorite("a", true)
    try await db.ingest(SkillScanner.scan(roots), origins: [:], exposures: SkillScanner.exposures(roots))   // rescan nao perde
    let items = try await db.catalog()
    #expect(items.filter { CatalogFilter.favorites.matches($0) }.map(\.dir) == ["a"])
    let state = String(decoding: try await db.exportState(), as: UTF8.self)
    #expect(state.contains("skill_favorite"))
    try await db.setFavorite("a", false)
    #expect(try await db.catalog().allSatisfy { !$0.favorite })
}
