import Foundation
import Testing
@testable import SkillCore

/// STATUS 9: copia identica numa ferramenta vira atalho para a pasta global (a copia vai para a Lixeira); desfazer devolve a pasta;
/// copia que mudou depois do plano e recusada sem tocar em nada; pasta propria e atalho ficam fora do plano.
@Test func identicalCopyBecomesALinkAndIsUndoable() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-c2l-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    func folder(_ root: URL, _ n: String, body: String = "corpo") throws {
        let d = root.appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n\(body)\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let aug = home.appendingPathComponent(".augment/skills")
    try folder(depot, "a"); try folder(depot, "b"); try fm.createDirectory(at: aug, withIntermediateDirectories: true)
    try folder(aug, "b")                                                                                                   // copia IDENTICA
    try fm.createSymbolicLink(at: aug.appendingPathComponent("a"), withDestinationURL: depot.appendingPathComponent("a")) // ja e atalho
    try folder(aug, "own", body: "so existe aqui")                                                                         // pasta propria
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)

    let plan = try await db.copyToLinkPlan()
    #expect(plan.entries.map(\.path) == [aug.appendingPathComponent("b").path])

    let res = try await db.applyCopyToLink(plan, lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(res.converted == 1 && res.refused.isEmpty)
    let link = try fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("b").path)
    #expect(!link.hasPrefix("/"))                                                                                    // relativo, como o CLI faz
    #expect(aug.appendingPathComponent("b").resolvingSymlinksInPath().path == depot.appendingPathComponent("b").resolvingSymlinksInPath().path)
    #expect(fm.fileExists(atPath: depot.appendingPathComponent("b/SKILL.md").path))                                // global intacta

    let undo = try await db.undoLastBatch(lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(undo.links == 1 && undo.trash == 1 && undo.refused == 0)
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("b").path)) == nil)              // voltou a ser pasta
    #expect(fm.fileExists(atPath: aug.appendingPathComponent("b/SKILL.md").path))
    #expect(try AppTrash.entries(root: home.appendingPathComponent("app-trash")).map(\.op) == ["move", "restore"])   // diario fora do banco

    // mudou depois do plano: nao e mais identica -> recusa, nada se move
    try Data("---\nname: b\ndescription: d\n---\nEDITADA\n".utf8).write(to: aug.appendingPathComponent("b/SKILL.md"))
    let r2 = try await db.applyCopyToLink(plan, lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(r2.converted == 0 && r2.refused.count == 1)
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("b").path)) == nil)
}

/// P-17 (decisao do usuario, 16/10): pasta APAGADA do lixo do app no Finder. O atalho fica (a ferramenta nao perde a skill),
/// a leva sai da fila e o "Desfazer ultimo" passa para a leva anterior em vez de recusar para sempre.
@Test func copyDeletedFromAppTrashLeavesUndoQueue() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-c2l-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills"), trash = home.appendingPathComponent("app-trash")
    for root in [depot, aug] {
        let d = root.appendingPathComponent("b"); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: b\ndescription: d\n---\ncorpo\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    #expect(try await db.applyCopyToLink(try await db.copyToLinkPlan(), lock: lock, home: home, trash: trash).converted == 1)

    try fm.removeItem(atPath: try #require(AppTrash.entries(root: trash).last).to)                   // apagada no Finder
    let u = try await db.undoLastBatch(lock: lock, home: home, trash: trash)
    #expect(u.links == 0 && u.trash == 0 && u.refused == 1 && u.why.first?.contains("apagada") == true)
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("b").path)) != nil)  // atalho fica
    let links = try await db.lastLinkBatch(), left = try await db.lastTrashBatch()
    #expect(links.isEmpty && left.isEmpty)                                                            // fila livre
}
