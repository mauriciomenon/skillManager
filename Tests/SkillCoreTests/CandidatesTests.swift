import Foundation
import Testing
@testable import SkillCore

/// Pastas fora do catalogo: o app PROPOE, o usuario aprova (so o que foi proposto), e so entao viram raiz escaneada.
@Test func candidatesAreProposedApprovedOnlyIfProposedAndProjectsAreValidated() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-cand-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: home.appendingPathComponent(".agents/skills"))
    func skill(_ rel: String, _ n: String) throws {
        let d = home.appendingPathComponent(rel).appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    try skill(".fx/skills", "x"); try skill(".pi/agent/skills", "y"); try skill(".pi/agent/skills", "z"); try skill(".agents/skills", "dep")
    let db = try Database(path: ":memory:")
    let env: [String: String] = [:]

    let p0 = try await db.rootProposals(lock: lock, home: home, env: env)
    let byTool = Dictionary(uniqueKeysWithValues: p0.proposed.map { ($0.tool, $0) })
    #expect(Set(byTool.keys) == ["fx", "pi"] && byTool["fx"]?.skillCount == 1 && byTool["pi"]?.skillCount == 2 && p0.approved.isEmpty)   // pi/agent/skills -> "pi", nao "agent"

    // so se aprova o que o app propos: caminho arbitrario e recusado e NADA e gravado (tudo ou nada)
    await #expect(throws: RootApproval.self) { try await db.approveCandidates([byTool["fx"]!.path, "/etc"], lock: lock, home: home, env: env) }
    let none = try await db.rootProposals(lock: lock, home: home, env: env)
    #expect(none.approved.isEmpty && none.proposed.count == 2)

    try await db.approveCandidates([byTool["fx"]!.path], lock: lock, home: home, env: env)
    let p1 = try await db.rootProposals(lock: lock, home: home, env: env)
    #expect(p1.proposed.map(\.tool) == ["pi"] && p1.approved.map(\.tool) == ["fx"])
    // aprovada = passa a ser raiz escaneada
    let approved = try await db.approvedRoots()
    #expect(StandardRoots.all(home: home, lock: lock, env: env, approved: approved).contains { $0.tool == "fx" })

    // projeto: so pasta absoluta, existente, que nao seja o HOME, a raiz do disco nem o deposito
    // inclui o PAI do deposito (`~/.agents`): aprovado como projeto, o deposito seria lido como se fosse de projeto
    for bad in [home.path, "/", home.appendingPathComponent(".agents/skills").path, home.appendingPathComponent(".agents").path, "relativo", home.appendingPathComponent("nao-existe").path] {
        await #expect(throws: RootApproval.self) { try await db.approveProject(bad, lock: lock, home: home) }
    }
    let proj = home.appendingPathComponent("meu-projeto"); try fm.createDirectory(at: proj, withIntermediateDirectories: true)
    try await db.approveProject(proj.path, lock: lock, home: home)
    let p2 = try await db.rootProposals(lock: lock, home: home, env: env)
    #expect(p2.approved.contains { $0.kind == .project && $0.path.hasSuffix("meu-projeto") })

    try await db.revokeRoot(path: byTool["fx"]!.path)
    #expect(try await db.rootProposals(lock: lock, home: home, env: env).proposed.map(\.tool).contains("fx"))     // volta a ser proposta
}
