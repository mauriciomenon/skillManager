import Foundation
import Testing
@testable import SkillCore

/// O `skills update` reinstala em todas as ferramentas detectadas (add -g -y sem -a). Se o usuario tirou a skill de uma ferramenta e o
/// atalho voltou, o app aponta e propoe tirar de novo SO aquele atalho.
@Test func skillRecreatedInExcludedToolIsSuggestedForRemoval() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-re-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let s = depot.appendingPathComponent("s"); try fm.createDirectory(at: s, withIntermediateDirectories: true)
    try Data("---\nname: s\ndescription: d\n---\n".utf8).write(to: s.appendingPathComponent("SKILL.md"))
    for t in ["augment", "bob"] {
        let r = home.appendingPathComponent(".\(t)/skills"); try fm.createDirectory(at: r, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: r.appendingPathComponent("s"), withDestinationURL: s)   // como se o update tivesse recriado
    }
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    try await db.setExcluded("s", tools: ["bob"], true)                     // o usuario tinha tirado do bob

    let item = try #require(try await db.catalog().first { $0.dir == "s" })
    #expect(item.reappearedTools == ["bob"] && CatalogFilter.reappeared.matches(item))
    let sug = try await db.suggestions(lock: lock, home: home)
    #expect(sug.map(\.kind).contains(.removeReappeared))
    let plan = try await db.bulkPlan(.removeReappeared, items: [item], lock: lock, home: home)
    #expect(plan.steps.map(\.path) == [home.appendingPathComponent(".bob/skills/s").path])   // so o do bob, nunca o do augment
    try await db.setExcluded("s", tools: ["bob"], false)                    // religou pela tela: esquece
    #expect(try await db.catalog().first { $0.dir == "s" }?.reappearedTools.isEmpty == true)
}
