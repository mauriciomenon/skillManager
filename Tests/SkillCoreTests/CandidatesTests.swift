import Foundation
import Testing
@testable import SkillCore

/// Revisao de seguranca: UM portao para aprovar, importar e usar. Importar grava o caminho RESOLVIDO (projeto), aplica as mesmas regras de
/// deposito/formato de candidata, e uma aprovacao cujo link foi reapontado para o HOME/deposito deixa de valer na hora de usar.
@Test func importUsesTheSameGateAsApprovalStoresTheCanonicalPathAndUseTimeRevalidates() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-gate-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: home.appendingPathComponent(".agents/skills"))
    for d in [".agents/skills", ".fx/skills", "real-proj", "forma-errada"] { try fm.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true) }
    let link = home.appendingPathComponent("link-proj")
    try fm.createSymbolicLink(at: link, withDestinationURL: home.appendingPathComponent("real-proj"))

    func row(_ p: String, _ k: String) -> String { #"{"path":"\#(p)","kind":"\#(k)","added_at":"x"}"# }
    let rows = [
        row(link.path, "project"),                                           // symlink valido: grava o RESOLVIDO
        row(home.appendingPathComponent(".agents").path, "project"),         // CONTEM o deposito: recusa
        row(home.appendingPathComponent(".fx/skills").path, "candidate"),    // formato de candidata: entra
        row(home.appendingPathComponent("forma-errada").path, "candidate"),  // pasta valida mas fora do formato: recusa
    ].joined(separator: ",")
    let json = Data("{\"version\":1,\"tables\":{\"approved_root\":[\(rows)]}}".utf8)
    let db = try Database(path: ":memory:")
    _ = try await db.importState(json, lock: lock, home: home)
    let stored = try await db.query("SELECT path, kind FROM approved_root ORDER BY path").compactMap { ($0["path"]?.string ?? "", $0["kind"]?.string ?? "") }
    let realProj = home.appendingPathComponent("real-proj").resolvingSymlinksInPath().path
    #expect(stored.count == 2 && stored.contains { $0.0 == realProj && $0.1 == "project" } && stored.contains { $0.0.hasSuffix(".fx/skills") && $0.1 == "candidate" })
    #expect(!stored.contains { $0.0.hasSuffix("link-proj") })                // o texto cru do arquivo nao e o que fica gravado

    // uso: o projeto gravado e uma pasta comum; se a aprovacao for trocada por um link que HOJE aponta para o HOME, deixa de valer
    let usable = try await db.usableApprovedRoots(lock: lock, home: home)
    #expect(usable.projects == [realProj] && usable.candidates.count == 1)
    try await db.exec("DELETE FROM approved_root")
    try await db.exec("INSERT INTO approved_root(path,kind,tool,added_at) VALUES(?, 'project', NULL, 'x')", [.text(link.path)])
    #expect(try await db.usableApprovedRoots(lock: lock, home: home).projects == [realProj])   // link ainda aponta para a pasta valida
    try fm.removeItem(at: link); try fm.createSymbolicLink(at: link, withDestinationURL: home)  // reapontado para o HOME
    #expect(try await db.usableApprovedRoots(lock: lock, home: home).projects.isEmpty)
    let shown = try await db.approvedRoots()
    #expect(shown.projects == [link.path])                                   // a UI ainda MOSTRA (para revogar)
}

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

/// Pasta candidata ilegivel: a contagem e nil ("pasta ilegivel"), nunca 0 (ilegivel != vazia).
@Test func unreadableCandidateFolderHasNoCount() throws {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("cand-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d.appendingPathComponent("s"), withIntermediateDirectories: true)
    try Data("---\nname: s\n---\n".utf8).write(to: d.appendingPathComponent("s/SKILL.md"))
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: d.path); try? FileManager.default.removeItem(at: d) }
    #expect(Database.countSkills(in: d) == 1)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: d.path)
    #expect(Database.countSkills(in: d) == nil)
}
