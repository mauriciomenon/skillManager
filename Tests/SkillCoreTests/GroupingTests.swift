import Foundation
import Testing
@testable import SkillCore

/// A MESMA skill replicada em varias ferramentas (copias reais identicas) e UM item; conteudo diferente continua sendo outro item.
@Test func identicalCopiesAcrossToolsAreOneItemAndDifferentContentIsAnother() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-grp-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: home.appendingPathComponent(".agents/skills"))
    func folder(_ rel: String, _ n: String, body: String) throws {
        let d = home.appendingPathComponent(rel).appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n\(body)\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    try folder(".agents/skills", "qt", body: "igual")                  // pasta global
    for t in [".augment/skills", ".bob/skills", ".codebuddy/skills"] { try folder(t, "qt", body: "igual") }   // copias reais identicas em 3 ferramentas
    try folder(".cursor/skills", "qt", body: "VARIANTE")             // mesmo nome, conteudo diferente
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    let items = try await db.catalog().filter { $0.dir == "qt" }
    #expect(items.count == 2)                                          // o grupo das copias identicas + a variante
    let group = try #require(items.first { $0.realCopies > 1 })
    #expect(group.realCopies == 4 && group.inDepot && Set(group.harnesses).isSuperset(of: ["augment", "bob", "codebuddy"]))
    #expect(group.key.hasSuffix(".agents/skills/qt"))                  // a representante e a da pasta global
    #expect(items.contains { $0.realCopies == 1 && $0.harnesses.contains("cursor") })
    // acoes e detalhe do grupo alcancam TODAS as copias dele (e nao a variante)
    let exp = try await db.exposures(of: group)
    #expect(exp.contains { $0.tool == "augment" } && !exp.contains { $0.tool == "cursor" })
}
