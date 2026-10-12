import Foundation
import Testing
@testable import SkillCore

/// O caso ".clawness so Claude": skill restrita vista por outra ferramenta -> plano de remover o link, aprovacao, aplicar, desfazer.
@Test func uniqueByPathKeepsOneExposurePerLink() {
    func e(_ p: String, _ t: String) -> Exposure { Exposure(path: p, skillDir: "x", tool: t, scope: "global", projectRoot: nil, mode: "symlink", realPath: nil) }
    #expect(Database.uniqueByPath([e("/a/x", "t1"), e("/a/x", "t2"), e("/b/x", "t1")]).map(\.path) == ["/a/x", "/b/x"])
}

@Test func misplacedLinkIsPlannedAppliedAndUndoneWithoutTouchingTheDepot() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-act-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let sec = depot.appendingPathComponent("sec"); try fm.createDirectory(at: sec, withIntermediateDirectories: true)
    try Data("---\nname: sec\ndescription: d\n---\n".utf8).write(to: sec.appendingPathComponent("SKILL.md"))
    for t in [".augment/skills", ".bob/skills"] {
        let root = home.appendingPathComponent(t); try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appendingPathComponent("sec"), withDestinationURL: sec)
    }
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    try await db.setCompat("sec", tools: ["augment"], validateAgainstCatalog: true)         // "so augment"

    let item = try #require(try await db.catalog().first { $0.name == "sec" })
    #expect(item.misplacedTools.contains("bob") && !item.misplacedTools.contains("augment") && CatalogFilter.misplaced.matches(item))

    let plan = try await db.planRemoveMisplaced(item, lock: lock, home: home)
    #expect(plan.steps.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent } == [".bob"])   // so o link da bob
    #expect(plan.refused.allSatisfy { $0.why == .readsDepotDirectly })                         // universais leem o deposito: nao ha link

    let res = try await db.applyLinks(plan, lock: lock, home: home)
    #expect(res.applied.count == 1 && !fm.fileExists(atPath: home.appendingPathComponent(".bob/skills/sec").path))
    #expect(fm.fileExists(atPath: sec.appendingPathComponent("SKILL.md").path) && fm.fileExists(atPath: home.appendingPathComponent(".augment/skills/sec").path))
    #expect(try await db.lastLinkBatch().count == 1)

    let undo = try await db.undoLastLinkBatch(lock: lock, home: home)
    #expect(undo.applied.count == 1 && (try? fm.destinationOfSymbolicLink(atPath: home.appendingPathComponent(".bob/skills/sec").path)) != nil)
    #expect(try await db.lastLinkBatch().isEmpty)                                              // nada mais para desfazer
}
