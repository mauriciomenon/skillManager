import Foundation
import Testing
@testable import SkillCore

/// Visao por projeto: a skill que aparece em `<proj>/.claude/skills` sabe o projeto, e o filtro `.project` a acha
/// (mesmo quando a copia do projeto e identica a global e vira UM item).
@Test func projectFilterFindsSkillsOfThatProject() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sm-proj-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let depot = dir.appendingPathComponent("agents/skills"), proj = dir.appendingPathComponent("proj/.claude/skills")
    for n in ["plain", "other"] {
        let d = depot.appendingPathComponent(n); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: depot.appendingPathComponent("plain"), to: proj.appendingPathComponent("plain"))
    let projRoot = dir.appendingPathComponent("proj").path
    let roots = [Root(tool: "agents", url: depot), Root(tool: "claude", url: proj, scope: "project", projectRoot: projRoot)]
    let db = try Database(path: ":memory:")
    try await db.ingest(SkillScanner.scan(roots), origins: [:], exposures: SkillScanner.exposures(roots))

    let items = try await db.catalog()
    let inProj = items.filter { CatalogFilter.project(projRoot).matches($0) }
    #expect(inProj.map(\.dir) == ["plain"])
    #expect(items.first { $0.dir == "other" }?.projects.isEmpty == true)
}
