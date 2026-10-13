import Foundation
import Testing
@testable import SkillCore

/// Skill de plugin nunca vira "pasta propria para a Lixeira": quebraria o plugin. Fica `.cannot` (no Claude: desligar no settings).
@Test func pluginSkillIsNeverTrashedByToolRemoval() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-pl-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let root = home.appendingPathComponent(".claude/plugins/cache/m/p/1.0/skills")
    let d = root.appendingPathComponent("ps"); try fm.createDirectory(at: d, withIntermediateDirectories: true)
    try Data("---\nname: ps\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    let roots = [Root(tool: "claude-code", url: root, kind: .plugin)]
    let db = try Database(path: ":memory:")
    try await db.ingest(SkillScanner.scan(roots), origins: [:], exposures: SkillScanner.exposures(roots))
    let plan = try await db.toolRemovalPlan(tool: "claude-code")
    #expect(plan.entries.map(\.action) == [.cannot])
}

/// Tirar as skills selecionadas de DUAS ferramentas numa acao: so os atalhos delas saem, a pasta global fica, e um desfazer volta tudo.
@Test func removingFromSeveralToolsSharesOneBatchAndUndoesTogether() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-mt-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let s = depot.appendingPathComponent("s"); try fm.createDirectory(at: s, withIntermediateDirectories: true)
    try Data("---\nname: s\ndescription: d\n---\n".utf8).write(to: s.appendingPathComponent("SKILL.md"))
    let roots = ["augment", "bob", "astrbot"].map { t -> URL in
        let r = home.appendingPathComponent(t == "astrbot" ? ".astrbot/data/skills" : ".\(t)/skills")
        try? fm.createDirectory(at: r, withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: r.appendingPathComponent("s"), withDestinationURL: s)
        return r
    }
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)

    let batch = UUID().uuidString
    for t in ["augment", "bob"] {
        let plan = try await db.toolRemovalPlan(tool: t, dirs: ["s"], lock: lock)
        _ = try await db.applyToolRemoval(plan, include: [.removeLink], lock: lock, home: home, batch: batch)
    }
    #expect(!fm.fileExists(atPath: roots[0].appendingPathComponent("s").path) && !fm.fileExists(atPath: roots[1].appendingPathComponent("s").path))
    #expect(fm.fileExists(atPath: roots[2].appendingPathComponent("s/SKILL.md").path))     // outra ferramenta intacta
    #expect(fm.fileExists(atPath: s.appendingPathComponent("SKILL.md").path))              // pasta global intacta
    let u = try await db.undoLastBatch(lock: lock, home: home)
    #expect(u.links == 2)                                                                  // as duas voltam juntas
}
