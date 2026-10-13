import Foundation
import Testing
@testable import SkillCore

/// "Onde aparece" de um item mostra so os caminhos DELE, nao os de outra skill com o mesmo nome de pasta.
@Test func detailShowsOnlyThisItemsPathsNotHomonyms() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-det-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills"), bob = home.appendingPathComponent(".bob/skills")
    for (root, body) in [(depot, "A"), (aug, "B")] {
        let d = root.appendingPathComponent("access"); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: access\ndescription: d\n---\n\(body)\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    try fm.createDirectory(at: bob, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: bob.appendingPathComponent("access"), withDestinationURL: depot.appendingPathComponent("access"))
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)

    let items = try await db.catalog().filter { $0.dir == "access" }
    #expect(items.count == 2)                                                     // conteudos diferentes = itens diferentes
    let global = try #require(items.first { $0.inDepot })
    let tools = Set(try await db.detail(of: global).exposures.compactMap { $0["tool"]?.string })
    #expect(tools.contains("bob") && !tools.contains("augment"))                  // o "access" do augment e outro item
}
