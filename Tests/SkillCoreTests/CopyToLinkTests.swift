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

    // pasta sumiu do lixo: o atalho NAO pode sair (a ferramenta ficaria sem a skill)
    let inTrash = try #require(AppTrash.entries(root: home.appendingPathComponent("app-trash")).last).to
    try fm.moveItem(atPath: inTrash, toPath: inTrash + ".x")
    let stuck = try await db.undoLastBatch(lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(stuck.links == 0 && stuck.trash == 0 && stuck.refused == 1)
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("b").path)) != nil)
    try fm.moveItem(atPath: inTrash + ".x", toPath: inTrash)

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
