import Foundation
import Testing
@testable import SkillCore

/// Skill protegida: nenhum plano de "tirar de ferramenta" a alcanca (por pagina da ferramenta, por selecao ou por voltar-depois-de-tirada).
@Test func protectedSkillIsRefusedByEveryRemovalPlan() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-pr-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let s = depot.appendingPathComponent("superpowers"); try fm.createDirectory(at: s, withIntermediateDirectories: true)
    try Data("---\nname: superpowers\ndescription: d\n---\n".utf8).write(to: s.appendingPathComponent("SKILL.md"))
    let bob = home.appendingPathComponent(".bob/skills"); try fm.createDirectory(at: bob, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: bob.appendingPathComponent("superpowers"), withDestinationURL: s)
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)

    #expect(try await db.protectedDirs().contains("superpowers"))                      // semente do plano
    let tool = try await db.toolRemovalPlan(tool: "bob", lock: lock)
    #expect(tool.entries.map(\.action) == [.cannot])
    let item = try #require(try await db.catalog().first { $0.dir == "superpowers" })
    #expect(item.isProtected)
    let links = try await db.planToolLinks(item, add: [], remove: ["bob"], lock: lock, home: home)
    #expect(links.steps.isEmpty && links.refused.map(\.why) == [.protected])

    try await db.setProtected("superpowers", false)                                   // liberou: volta a poder
    #expect(try await db.toolRemovalPlan(tool: "bob", lock: lock).entries.map(\.action) == [.removeLink])
}
