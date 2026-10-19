import Foundation
import Testing
@testable import SkillCore

/// 19/10: mudancas feitas FORA do app (a mao, outro app, acidente) e o que o `skills update` apaga. O app avisa; o usuario decide.

private func tmp() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("pers-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}
private func skill(_ root: URL, _ name: String, body: String = "corpo") throws {
    let d = root.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try Data("---\nname: \(name)\ndescription: d\n---\n\(body)\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
}

@Test func skillRemovedFromToolOutsideAppIsReportedAndCanBeRemembered() async throws {
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills"), droid = home.appendingPathComponent(".factory/skills")
    for n in ["x", "y", "z"] { try skill(depot, n) }
    try skill(droid, "x", body: "versao do droid"); try skill(droid, "y"); try skill(droid, "keep")
    let db = try Database(path: ":memory:")
    func scan() async throws {
        let r = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true), Root(tool: "droid", url: droid)])
        try await db.ingest(r.infos, origins: [:], exposures: r.exposures)
    }
    try await scan()
    #expect(try await db.goneExposures().isEmpty)

    // outra versao (mesma pasta, conteudo diferente): o detalhe mostra onde
    let items = try await db.catalog()
    let depotX = try #require(items.first { $0.dir == "x" && $0.inDepot })
    #expect(IssueGuide.otherVersions(of: depotX, in: items).map(\.harnesses) == [["droid"]])

    // tirou x e y do Droid a mao; z saiu da pasta global (desinstalada: nao e "tirar de uma ferramenta")
    try FileManager.default.removeItem(at: droid.appendingPathComponent("x"))
    try FileManager.default.removeItem(at: droid.appendingPathComponent("y"))
    try FileManager.default.removeItem(at: depot.appendingPathComponent("z"))
    try await scan()
    #expect(try await db.goneExposures().map { "\($0.dir)@\($0.tool)" }.sorted() == ["x@droid", "y@droid"])

    // y voltou sozinha: o aviso some
    try skill(droid, "y")
    try await scan()
    let gone = try await db.goneExposures()
    #expect(gone.map(\.dir) == ["x"])

    // lembrar como retirada: se o `skills update` recolocar, vira "voltou depois de tirada"
    try await db.resolveGone(gone, remember: true)
    #expect(try await db.goneExposures().isEmpty)
    try skill(droid, "x")
    try await scan()
    #expect(try await db.catalog().first { $0.dir == "x" && $0.inDepot }?.reappearedTools == ["droid"])
    #expect(try await db.goneExposures().isEmpty)
}

/// Foi acidente: "Recolocar" poe o atalho da pasta global de volta (plano, aplicar, desfazer). O desfazer do app nao vira aviso.
@Test func goneSkillCanBeReplacedAndAppUndoIsNotReported() async throws {
    let fm = FileManager.default
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills")
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills"), bob = home.appendingPathComponent(".bob/skills")
    try skill(depot, "sec")
    for r in [aug, bob] {
        try fm.createDirectory(at: r, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: r.appendingPathComponent("sec"), withDestinationURL: depot.appendingPathComponent("sec"))
    }
    let db = try Database(path: ":memory:")
    func scan() async throws {
        let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
        try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    }
    try await scan()
    try fm.removeItem(at: aug.appendingPathComponent("sec"))          // apagado fora do app
    try await scan()
    let gone = try await db.goneExposures()
    #expect(gone.map(\.tool) == ["augment"])

    let r = try await db.planReplaceGone(gone + [GoneExposure(dir: "sumiu", kind: .pure, tool: "bob", path: "/x/sumiu", goneAt: "")], lock: lock, home: home)
    #expect(r.plan.steps.map(\.path) == [aug.appendingPathComponent("sec").path])
    #expect(r.plan.refused.map(\.why) == [.targetMissing])            // fora da pasta global: nunca recria copia
    #expect(try await db.applyLinks(r.plan, lock: lock, home: home).applied.count == 1)
    try await scan()
    #expect(try await db.goneExposures().isEmpty)                      // voltou: o aviso some

    try await db.undoLastLinkBatch(lock: lock, home: home)             // o proprio app tirou: o diario explica, sem aviso
    try await scan()
    #expect(try await db.goneExposures().isEmpty)
}

@Test func ruleRemovalAndUninstalledToolAreNotReported() async throws {
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills"), droid = home.appendingPathComponent(".factory/skills")
    try skill(depot, "x"); try skill(droid, "x", body: "outra"); try skill(droid, "w", body: "outra")
    let db = try Database(path: ":memory:")
    func scan(_ roots: [Root]) async throws { let r = SkillScanner.inspect(roots); try await db.ingest(r.infos, origins: [:], exposures: r.exposures) }
    let both = [Root(tool: "agents", url: depot, required: true), Root(tool: "droid", url: droid)]
    try await scan(both)
    try await db.setCompat("x", tools: ["claude-code"])          // regra "so Claude": sair do Droid e a regra funcionando
    try FileManager.default.removeItem(at: droid.appendingPathComponent("x"))
    try await scan(both)
    #expect(try await db.goneExposures().isEmpty)
    try FileManager.default.removeItem(at: droid)                 // ferramenta inteira sumiu: nao vira um aviso por skill
    try await scan([Root(tool: "agents", url: depot, required: true)])
    #expect(try await db.goneExposures().isEmpty)
}

@Test func cliOverwriteListsOnlyDifferentRealFoldersInNonUniversalTools() throws {
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills")
    let droid = home.appendingPathComponent(".factory/skills"), oc = home.appendingPathComponent(".config/opencode/skills")
    let specs = [HarnessSpec(id: "droid", name: "Droid", projectDir: ".factory/skills", global: .home(".factory/skills")),
                 HarnessSpec(id: "opencode", name: "OpenCode", projectDir: ".agents/skills", global: .home(".config/opencode/skills"))]
    for n in ["x", "y", "z"] { try skill(depot, n) }
    try skill(droid, "x", body: "versao do droid")     // diferente: o CLI apagaria
    try skill(droid, "y")                              // identica: o CLI troca por atalho sem perder nada
    try FileManager.default.createDirectory(at: droid, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: droid.appendingPathComponent("z"), withDestinationURL: depot.appendingPathComponent("z"))
    try skill(oc, "x", body: "versao do opencode")     // universal: o CLI nunca escreve aqui
    let risk = try CLIOverwrite.atRisk(names: ["x", "y", "z"], depot: depot, harnesses: specs, home: home, env: [:])
    #expect(risk.map { "\($0.name)@\($0.tools)" } == [#"x@["droid"]"#])

    // mudou depois do aviso: recusa, nada sai do lugar
    try Data("editada".utf8).write(to: droid.appendingPathComponent("x/extra.md"))
    let trash = home.appendingPathComponent("trash")
    #expect(throws: CLIOverwrite.Changed.self) { try CLIOverwrite.keep(risk, trash: trash) }
    #expect(FileManager.default.fileExists(atPath: droid.appendingPathComponent("x/SKILL.md").path))

    // com o aviso em dia: vai para o lixo do app, com diario (Devolver)
    let fresh = try CLIOverwrite.atRisk(names: ["x"], depot: depot, harnesses: specs, home: home, env: [:])
    let moved = try CLIOverwrite.keep(fresh, trash: trash)
    #expect(moved.count == 1 && !FileManager.default.fileExists(atPath: droid.appendingPathComponent("x").path))
    #expect(try AppTrash.pending(root: trash).map(\.from) == [droid.appendingPathComponent("x").path])
}
