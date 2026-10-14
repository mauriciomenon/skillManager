import Foundation
import Testing
@testable import SkillCore

/// STATUS 10: ligar uma skill global num projeto aprovado (um atalho por pasta de skills que o projeto ja tem; `.agents/skills`
/// compartilhada vira UM atalho) e tirar de novo (so atalhos; copia real do projeto fica). Projeto nao aprovado: recusa.
@Test func linkAGlobalSkillIntoAnApprovedProjectAndBack() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-pl-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    func folder(_ root: URL, _ n: String) throws {
        let d = root.appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    try folder(depot, "s"); try folder(depot, "t")
    let proj = home.appendingPathComponent("proj")
    for d in [".claude/skills", ".agents/skills"] { try fm.createDirectory(at: proj.appendingPathComponent(d), withIntermediateDirectories: true) }
    try folder(proj.appendingPathComponent(".claude/skills"), "t")                       // copia REAL de projeto: nunca tocada
    let db = try Database(path: ":memory:")
    await #expect(throws: Database.ProjectLinkError.self) { try await db.projectLinkPlan(dir: "s", project: proj.path, add: true, lock: lock) }
    try await db.approveProject(proj.path, lock: lock, home: home)

    let add = try await db.projectLinkPlan(dir: "s", project: proj.path, add: true, lock: lock)
    #expect(Set(add.steps.map(\.path)) == [proj.appendingPathComponent(".claude/skills/s").path, proj.appendingPathComponent(".agents/skills/s").path])
    let only = try await db.projectLinkPlan(dir: "s", project: proj.path, add: true, restrictedTo: ["claude-code"], lock: lock)
    #expect(only.steps.map(\.path) == [proj.appendingPathComponent(".claude/skills/s").path])   // restricao respeitada
    let amp = try await db.projectLinkPlan(dir: "s", project: proj.path, add: true, restrictedTo: ["amp"], lock: lock)
    #expect(amp.steps.isEmpty && amp.refused.contains { $0.why == .outsideRestriction })        // `.agents/skills` tambem e lida por outras
    #expect(try await db.applyLinks(add, lock: lock, home: home).applied.count == 2)
    #expect(fm.fileExists(atPath: proj.appendingPathComponent(".claude/skills/s/SKILL.md").path))

    // rescan com o projeto aprovado; tirar: os atalhos de `s` saem; a copia real de `t` e recusada
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:], approved: try await db.approvedRoots()))
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    let rm = try await db.projectLinkPlan(dir: "s", project: proj.path, add: false, lock: lock)
    #expect(rm.steps.count == 2 && rm.steps.allSatisfy { $0.kind == .remove })
    #expect(try await db.applyLinks(rm, lock: lock, home: home).applied.count == 2)
    #expect(!fm.fileExists(atPath: proj.appendingPathComponent(".claude/skills/s").path) && fm.fileExists(atPath: depot.appendingPathComponent("s/SKILL.md").path))
    let keep = try await db.projectLinkPlan(dir: "t", project: proj.path, add: false, lock: lock)
    #expect(keep.steps.isEmpty && keep.refused.contains { $0.why == .notASymlink })
}
