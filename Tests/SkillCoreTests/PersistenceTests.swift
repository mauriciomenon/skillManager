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

    // clone git com a mesma arvore da pasta global: o hash ignora `.git`, mas o CLI apagaria os commits locais
    try skill(droid, "y")
    try FileManager.default.createDirectory(at: droid.appendingPathComponent("y/.git"), withIntermediateDirectories: true)
    #expect(try CLIOverwrite.atRisk(names: ["y"], depot: depot, harnesses: specs, home: home, env: [:]).map(\.name) == ["y"])
    try FileManager.default.removeItem(at: droid.appendingPathComponent("y/.git"))

    // pasta real que apareceu depois do aviso mostrado: o usuario nao a viu
    try skill(droid, "w", body: "nova")
    try skill(depot, "w")
    #expect(try CLIOverwrite.appearedSince(risk, names: ["x", "w"], depot: depot, harnesses: specs, home: home, env: [:]).map(\.name) == ["w"])
    try FileManager.default.removeItem(at: droid.appendingPathComponent("w"))

    // mudou depois do aviso: recusa, nada sai do lugar
    try Data("editada".utf8).write(to: droid.appendingPathComponent("x/extra.md"))
    let trash = home.appendingPathComponent("trash")
    #expect(throws: CLIOverwrite.Changed.self) { try CLIOverwrite.keep(risk, trash: trash, depot: depot) }
    #expect(FileManager.default.fileExists(atPath: droid.appendingPathComponent("x/SKILL.md").path))

    // com o aviso em dia: vai para o lixo do app, com diario (Devolver)
    let fresh = try CLIOverwrite.atRisk(names: ["x"], depot: depot, harnesses: specs, home: home, env: [:])
    let moved = try CLIOverwrite.keep(fresh, trash: trash, depot: depot)
    #expect(moved.count == 1 && !FileManager.default.fileExists(atPath: droid.appendingPathComponent("x").path))
    #expect(try AppTrash.pending(root: trash).map(\.from) == [droid.appendingPathComponent("x").path])

    // o CLI NAO reinstalou (skill ja em dia): a copia do usuario volta ao lugar, nao fica a ferramenta sem a skill
    let g = CLIOverwrite.giveBack(moved, trash: trash, depot: depot)
    #expect(g.back == [droid.appendingPathComponent("x").path] && g.stayed.isEmpty && g.failed.isEmpty)
    #expect(try String(contentsOf: droid.appendingPathComponent("x/SKILL.md"), encoding: .utf8).contains("versao do droid"))

    // o CLI reinstalou (atalho no lugar): a versao antiga fica no lixo, com Devolver
    let again = try CLIOverwrite.keep(try CLIOverwrite.atRisk(names: ["x"], depot: depot, harnesses: specs, home: home, env: [:]), trash: trash, depot: depot)
    try FileManager.default.createSymbolicLink(at: droid.appendingPathComponent("x"), withDestinationURL: depot.appendingPathComponent("x"))
    let g2 = CLIOverwrite.giveBack(again, trash: trash, depot: depot)
    #expect(g2.stayed == [droid.appendingPathComponent("x").path] && g2.back.isEmpty)
}

/// omp (19/10): ferramenta desinstalada DEPOIS do aviso: a linha sai sozinha (o Recolocar nao teria onde pôr o atalho).
@Test func goneWarningDisappearsWhenTheWholeToolIsRemoved() async throws {
    let fm = FileManager.default
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills")
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills")
    try skill(depot, "sec")
    try fm.createDirectory(at: aug, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: aug.appendingPathComponent("sec"), withDestinationURL: depot.appendingPathComponent("sec"))
    let db = try Database(path: ":memory:")
    func scan() async throws {
        let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
        try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    }
    try await scan()
    try fm.removeItem(at: aug.appendingPathComponent("sec"))
    try await scan()
    #expect(try await db.goneExposures().map(\.tool) == ["augment"])
    try fm.removeItem(at: home.appendingPathComponent(".augment"))
    try await scan()
    #expect(try await db.goneExposures().isEmpty)
}

/// Gemini (19/10): o desfazer do app com o scan anterior MAIS NOVO que o atalho criado: a hora do diario acompanha o desfazer
/// (antes parecia antigo e a retirada do proprio app virava aviso); skill desinstalada depois do aviso limpa a linha.
@Test func appUndoAfterLaterScanIsNotReportedAndUninstallClearsWarning() async throws {
    let fm = FileManager.default
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills")
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills"), bob = home.appendingPathComponent(".bob/skills")
    try skill(depot, "sec"); try skill(depot, "outra")
    for r in [aug, bob] { try fm.createDirectory(at: r, withIntermediateDirectories: true) }
    try fm.createSymbolicLink(at: aug.appendingPathComponent("outra"), withDestinationURL: depot.appendingPathComponent("outra"))
    let db = try Database(path: ":memory:")
    func scan() async throws {
        let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
        try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    }
    try await scan()
    let item = try #require(try await db.catalog().first { $0.name == "sec" })
    let plan = try await db.planToolLinks(item, add: ["bob"], remove: [], lock: lock, home: home)
    #expect(try await db.applyLinks(plan, lock: lock, home: home).applied.count == 1)
    try await scan()
    // o scan seguinte e o diario "envelhecem": o scan guardado fica de 2026-01-01, a criacao do atalho de antes dele
    try await db.exec("UPDATE stat_snapshot SET ts='2026-01-01T00-00-00Z'")
    try await db.exec("UPDATE recovery_history SET ts='2025-12-31T00-00-00Z'")
    try await db.undoLastLinkBatch(lock: lock, home: home)         // o app desfaz AGORA: o ts do diario passa a ser agora
    try await scan()
    #expect(try await db.goneExposures().isEmpty)

    // desinstalada de tudo depois do aviso: a linha sai sozinha
    try fm.removeItem(at: aug.appendingPathComponent("outra"))
    try await scan()
    #expect(try await db.goneExposures().map(\.dir) == ["outra"])
    try fm.removeItem(at: depot.appendingPathComponent("outra"))
    try await scan()
    #expect(try await db.goneExposures().isEmpty)
}

/// Cursor (19/10): os testes montam specs a mao; aqui o catalogo real confirma o que elas supoem (universal = le `.agents/skills`).
@Test func realCatalogUniversalToolsMatchTheTestAssumptions() {
    func spec(_ id: String) -> HarnessSpec? { Harnesses.all.first { $0.id == id } }
    #expect(spec("droid")?.projectDir == ".agents/skills" && spec("opencode")?.projectDir == ".agents/skills")
    #expect(spec("claude-code").map { $0.projectDir != ".agents/skills" } == true)
}

/// `skills add <fonte> --list` (saida REAL do 1.7.2, 19/10): so os nomes, nao as descricoes nem as linhas de status.
@Test func listedNamesReadsOnlySkillNames() throws {
    let bar = "\u{2502}", dia = "\u{25C7}", esc = "\u{1B}"
    let out = """
        \(bar)
        \(dia)  Agent detected \u{2014} installing non-interactively
        \(esc)[?25l\(bar)
        \(dia)  Found 2 skills
        \(esc)[?25h
        \(bar)
        \(dia)  Available Skills
        \(bar)
        \(bar)    alpha-skill
        \(bar)
        \(bar)      Primeira
        \(bar)
        \(bar)    beta
        \(bar)
        \(bar)      Segunda

        \(bar)
        \u{2514}  Use --skill <name> to install specific skills
        """
    #expect(SkillsCommands.listedNames(out) == ["alpha-skill", "beta"])
    #expect(SkillsCommands.listing(out).complete)
    // uma linha no recuo dos nomes que o app nao entende (nome com espaco): a lista deixa de ser "completa"
    let odd = out.replacingOccurrences(of: "\(bar)    beta", with: "\(bar)    Nome Com Espaco")
    #expect(SkillsCommands.listing(odd).names == ["alpha-skill"] && !SkillsCommands.listing(odd).complete)
    // conferido = instalado: so os nomes listados vao ao comando (--skill); sem lista, o comando de sempre
    #expect(try SkillsCommands.add(source: "o/r", only: ["alpha-skill", "beta"]).argv == ["add", "o/r", "--skill", "alpha-skill", "beta", "-g", "-y", "--json"])
    #expect(try SkillsCommands.add(source: "o/r").argv == ["add", "o/r", "-g", "-y", "--json"])
    #expect(SkillsCommands.listedNames("nada reconhecivel").isEmpty)
    #expect(throws: (any Error).self) { _ = try SkillsCommands.addList(source: "--evil") }
}

/// Cursor/Codex (19/10): raiz de ferramenta ilegivel nao faz a skill virar orfa; so "nao existe" conta como ausente.
@Test func unreadableToolRootIsNotAbsent() throws {
    let fm = FileManager.default
    let root = tmp().appendingPathComponent("tool")
    try skill(root, "solo")
    #expect(LockFile.realDir("solo", in: [root]))
    #expect(!LockFile.realDir("nao-existe", in: [root]))
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
    #expect(LockFile.realDir("solo", in: [root]))              // permissao negada != ausente
}

/// Codex (19/10): atalho com nome diferente do destino (`augment/bar -> agents/foo`): Recolocar nao o refaz, nem instala outra skill `bar`.
@Test func replaceNeverGuessesAnAliasTarget() async throws {
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills")
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    try skill(depot, "foo"); try skill(depot, "bar", body: "outra skill")
    let db = try Database(path: ":memory:")
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    let alias = GoneExposure(dir: "bar", kind: .pure, tool: "augment", path: "/x/bar", goneAt: "", target: "foo")
    #expect(alias.isAlias)
    let p = try await db.planReplaceGone([alias], lock: lock, home: home)
    #expect(p.plan.steps.isEmpty && p.plan.refused.count == 1)
}

/// Codex (19/10): pasta de ferramenta que e atalho para uma SUBPASTA da pasta global nunca entra no aviso nem e movida.
@Test func toolFolderInsideDepotIsNeverAtRiskNorMoved() throws {
    let home = tmp(), depot = home.appendingPathComponent(".agents/skills")
    try skill(depot.appendingPathComponent("container"), "x", body: "dentro do deposito")
    try skill(depot, "x", body: "outra")
    let augment = home.appendingPathComponent(".augment/skills")
    try FileManager.default.createDirectory(at: augment.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: augment, withDestinationURL: depot.appendingPathComponent("container"))
    let specs = [HarnessSpec(id: "augment", name: "Augment", projectDir: ".augment/skills", global: .home(".augment/skills"))]
    #expect(try CLIOverwrite.atRisk(names: ["x"], depot: depot, harnesses: specs, home: home, env: [:]).isEmpty)
    let forged = CLIOverwrite.AtRisk(name: "x", tools: ["augment"], path: augment.appendingPathComponent("x").path, hash: try GitTree.sha(of: augment.appendingPathComponent("x")))
    #expect(throws: CLIOverwrite.Changed.self) { try CLIOverwrite.keep([forged], trash: home.appendingPathComponent("trash"), depot: depot) }
    #expect(FileManager.default.fileExists(atPath: depot.appendingPathComponent("container/x/SKILL.md").path))
}
