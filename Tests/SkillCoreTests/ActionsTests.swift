import Foundation
import Testing
@testable import SkillCore

/// O caso ".clawness so Claude": skill restrita vista por outra ferramenta -> plano de remover o link, aprovacao, aplicar, desfazer.
/// Revisao externa (Codex, rodada 2): o desfazer desfaz UMA aplicacao (batch), nao "o que caiu no mesmo segundo"; e o plano de um item
/// nao alcanca links de OUTRA skill de mesmo nome.
@Test func undoTouchesOnlyTheLastBatchAndPlansStayWithinTheSelectedItem() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-batch-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    func folder(_ root: URL, _ n: String) throws {
        let d = root.appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let aug = home.appendingPathComponent(".augment/skills"), bob = home.appendingPathComponent(".bob/skills")
    try folder(depot, "s1"); try folder(depot, "s2")
    try fm.createDirectory(at: bob, withIntermediateDirectories: true); try fm.createDirectory(at: aug, withIntermediateDirectories: true)
    for n in ["s1", "s2"] { try fm.createSymbolicLink(at: bob.appendingPathComponent(n), withDestinationURL: depot.appendingPathComponent(n)) }
    try folder(aug, "s1")                                                    // outra pasta "s1" em augment...
    try Data("---\nname: s1\ndescription: d\n---\nCONTEUDO DIFERENTE\n".utf8).write(to: aug.appendingPathComponent("s1/SKILL.md"))   // ...com OUTRO conteudo = outra skill (copia identica seria o mesmo item)
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    for n in ["s1", "s2"] { try await db.setCompat(n, tools: ["claude-code"], validateAgainstCatalog: true) }   // so claude-code: bob/augment ficam fora da regra

    let items = try await db.catalog()
    let s1 = try #require(items.first { $0.dir == "s1" && $0.key == depot.appendingPathComponent("s1").resolvingSymlinksInPath().path })
    let plan1 = try await db.planRemoveMisplaced(s1, lock: lock, home: home)
    let touched = (plan1.steps.map(\.path) + plan1.refused.map(\.path))
    #expect(!touched.contains { $0.hasPrefix(aug.path) })                    // a `s1` real de augment e OUTRO item: fora deste plano
    #expect(plan1.steps.map(\.path) == [bob.appendingPathComponent("s1").path])

    // duas aplicacoes no mesmo segundo: desfazer volta so a ULTIMA
    _ = try await db.applyLinks(plan1, lock: lock, home: home)
    let s2 = try #require(items.first { $0.dir == "s2" })
    _ = try await db.applyLinks(try await db.planRemoveMisplaced(s2, lock: lock, home: home), lock: lock, home: home)
    #expect(try await db.lastLinkBatch().count == 1)
    _ = try await db.undoLastLinkBatch(lock: lock, home: home)
    #expect((try? fm.destinationOfSymbolicLink(atPath: bob.appendingPathComponent("s2").path)) != nil)    // s2 voltou
    #expect((try? fm.destinationOfSymbolicLink(atPath: bob.appendingPathComponent("s1").path)) == nil)    // s1 continua removido (outra leva)
}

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

/// Tela "Ferramentas desta skill": ligar em uma ferramenta cria atalho da pasta global; desligar remove so o atalho.
@Test func toolLinksAddAndRemoveOnlyTouchLinks() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-tl-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let sec = depot.appendingPathComponent("sec"); try fm.createDirectory(at: sec, withIntermediateDirectories: true)
    try Data("---\nname: sec\ndescription: d\n---\n".utf8).write(to: sec.appendingPathComponent("SKILL.md"))
    let aug = home.appendingPathComponent(".augment/skills"), bob = home.appendingPathComponent(".bob/skills")
    for r in [aug, bob] { try fm.createDirectory(at: r, withIntermediateDirectories: true) }
    try fm.createSymbolicLink(at: aug.appendingPathComponent("sec"), withDestinationURL: sec)
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    let item = try #require(try await db.catalog().first { $0.name == "sec" })

    let plan = try await db.planToolLinks(item, add: ["bob"], remove: ["augment"], lock: lock, home: home)
    #expect(plan.steps.map(\.kind) == [.create, .remove])
    let res = try await db.applyLinks(plan, lock: lock, home: home)
    #expect(res.applied.count == 2)
    #expect(fm.fileExists(atPath: bob.appendingPathComponent("sec/SKILL.md").path))           // atalho novo leva ao conteudo
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("sec").path)) == nil)
    #expect(fm.fileExists(atPath: sec.appendingPathComponent("SKILL.md").path))               // pasta global intacta

    // restrita a augment: ligar em bob e recusado (criaria na hora o alerta "fora da regra")
    try await db.setCompat("sec", kind: item.kind, tools: ["augment"], validateAgainstCatalog: false)
    let restricted = try #require(try await db.catalog().first { $0.name == "sec" })
    let r2 = try await db.planToolLinks(restricted, add: ["bob", "augment"], remove: [], lock: lock, home: home)
    #expect(r2.refused.map(\.why) == [.outsideRestriction])
    #expect(!r2.steps.contains { $0.path.contains("/bob") })
}
