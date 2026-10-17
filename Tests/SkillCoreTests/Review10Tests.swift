import Foundation
import Testing
@testable import SkillCore

/// Revisao 10 (P1): a raiz da ferramenta virou atalho para a pasta global DEPOIS do plano. A "copia identica" agora e a propria
/// skill global: aplicar tem de recusar e nada pode ir para o lixo.
@Test func toolRemovalRefusesWhenToolRootBecameTheGlobalFolder() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-r10-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills")
    for d in [depot.appendingPathComponent("b"), aug.appendingPathComponent("b")] {
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: b\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    let plan = try await db.toolRemovalPlan(tool: "augment", lock: lock)
    #expect(plan.entries.map(\.action) == [.trashCopy])

    try fm.removeItem(at: aug)
    try fm.createSymbolicLink(at: aug, withDestinationURL: depot)
    let res = try await db.applyToolRemoval(plan, include: [.trashCopy], lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(res.trashed == 0 && res.refused.count == 1)
    #expect(fm.fileExists(atPath: depot.appendingPathComponent("b/SKILL.md").path))
}

/// Revisao 10 (P1): a grade tira pelo NOME no global; skill de projeto nunca pode virar a remocao de outra global de mesmo nome.
@Test func gridRefusesRemovingAProjectSkillByName() {
    var i = CatalogItem(key: "/p/.bob/skills/foo", name: "foo", kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil,
                        description: "", health: .ok, tools: ["bob"], copies: 1, broken: false, restrictedTo: nil)
    i.dir = "foo"; i.projects = ["/p"]
    let plan = ToolGrid.plan([i], wanted: [i.key: ["bob": .removed]], direct: [])
    #expect(plan.removals.isEmpty && plan.refused.count == 1)
}

/// Revisao 10 (P1): `---` recuado dentro de `description: |` e texto, nao o fim do cabecalho.
@Test func setFieldIgnoresIndentedDashesInsideBlockScalar() throws {
    let src = "---\nname: x\ndescription: |\n  antes\n  ---\n  depois\n---\ncorpo\n"
    let out = try SkillDoc.setField(src, key: "description", value: "nova")
    #expect(out == "---\nname: x\ndescription: \"nova\"\n---\ncorpo\n")
}

/// Revisao 10 (P1): `[["skills.config"]]` e uma tabela de chave unica com ponto, nao `[[skills.config]]`.
@Test func tomlQuotedDottedKeyIsNotSkillsConfig() {
    #expect(ToolConfig.tomlKey("\"skills.config\"") != "skills.config")
    #expect(ToolConfig.tomlKey("\"skills\".config") == "skills.config")
}

/// Revisao 10: pasta oculta que o lock conhece (`.clawness`) nao e "entrada orfa".
@Test func driftCountsHiddenFolderKnownToTheLock() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-r10d-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent("skills")
    try fm.createDirectory(at: depot.appendingPathComponent(".clawness"), withIntermediateDirectories: true)
    try fm.createDirectory(at: depot.appendingPathComponent(".git"), withIntermediateDirectories: true)
    let lockURL = home.appendingPathComponent("lock.json")
    try Data(#"{"version":3,"skills":{".clawness":{"source":"o/r","sourceType":"github","skillFolderHash":"a"}}}"#.utf8).write(to: lockURL)
    let d = try LockFile(url: lockURL, skillsDir: depot).drift()
    #expect(d.orphanEntries.isEmpty && d.unmanaged.isEmpty)
}

/// Revisao 10: linha rasgada no diario do lixo (queda no meio do append) nao apaga as outras; o proximo append comeca em linha nova.
@Test func trashJournalSurvivesATornLine() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("sm-r10t-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let a = root.appendingPathComponent("src/a"); try fm.createDirectory(at: a, withIntermediateDirectories: true)
    let trash = root.appendingPathComponent("trash")
    _ = try AppTrash.move(a, reason: "t", root: trash)
    let j = try FileHandle(forWritingTo: trash.appendingPathComponent("journal.jsonl"))
    try j.seekToEnd(); try j.write(contentsOf: Data(#"{"at":"x","op":"mo"#.utf8)); try j.close()
    #expect(try AppTrash.entries(root: trash).count == 1)
    let b = root.appendingPathComponent("src/b"); try fm.createDirectory(at: b, withIntermediateDirectories: true)
    _ = try AppTrash.move(b, reason: "t", root: trash)
    #expect(try AppTrash.pending(root: trash).count == 2)
}

/// Codex 6: ~/.bob/skills e atalho para ~/.augment/skills. Tirar de uma tiraria das duas: o plano recusa nas duas.
@Test func toolRemovalRefusesFolderSharedWithAnotherTool() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-shared-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills"), bob = home.appendingPathComponent(".bob")
    try fm.createDirectory(at: aug.appendingPathComponent("b"), withIntermediateDirectories: true)
    try fm.createDirectory(at: bob, withIntermediateDirectories: true)
    try fm.createDirectory(at: depot, withIntermediateDirectories: true)
    try Data("---\nname: b\ndescription: d\n---\n".utf8).write(to: aug.appendingPathComponent("b/SKILL.md"))
    try fm.createSymbolicLink(at: bob.appendingPathComponent("skills"), withDestinationURL: aug)
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    for t in ["augment", "bob"] {
        let p = try await db.toolRemovalPlan(tool: t, lock: lock)
        #expect(p.entries.map(\.action) == [.cannot], "\(t): \(p.entries) \(r.exposures.map { "\($0.tool) \($0.path)" })")
    }
}

/// Maquina nova: sem pasta global e sem lock, e o app nunca viu lock -> scan NAO aborta. Ja viu lock -> pasta ausente aborta (12/10).
@Test func missingGlobalFolderAbortsUnlessFreshMachine() {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("fresh-\(UUID().uuidString)")
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: home.appendingPathComponent(".agents/skills"))
    #expect(SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:], neverSawLock: true)).unreadable.isEmpty)
    #expect(!SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:], neverSawLock: false)).unreadable.isEmpty)
}

/// Caca de 15/10 (A2): tirar (vai para o lixo do app) e depois "Devolver" pela aba Lixo -- o lote nao pode travar o "Desfazer ultimo".
@Test func undoSkipsItemsAlreadyReturnedFromTheAppTrash() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-undo-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let aug = home.appendingPathComponent(".augment/skills"), trash = home.appendingPathComponent("app-trash")
    for d in [depot.appendingPathComponent("b"), aug.appendingPathComponent("b")] {
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: b\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    let plan = try await db.toolRemovalPlan(tool: "augment", lock: lock)
    #expect(try await db.applyToolRemoval(plan, include: [.trashCopy], lock: lock, home: home, trash: trash).trashed == 1)
    try AppTrash.restore(try AppTrash.pending(root: trash)[0], allowed: [Root(tool: "augment", url: aug)], root: trash, depot: depot)
    let u = try await db.undoLastBatch(lock: lock, home: home, trash: trash)
    #expect(u.refused == 0)
    #expect(try await db.lastBatchRows().isEmpty)   // nada preso na fila
}

/// Caca de 15/10: (A5) pasta da ferramenta atras de atalho (dotfiles) e (A6) skill da pasta global que e ela propria um atalho
/// (skill local em desenvolvimento): o plano era valido e a aplicacao recusava com "a skill nao existe mais".
@Test func exposeWorksThroughSymlinkedToolRootAndSymlinkedDepotSkill() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("lk-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    let depot = base.appendingPathComponent("home/.agents/skills"), dev = base.appendingPathComponent("code/my-skill")
    let deep = base.appendingPathComponent("dotfiles/deep/config/opencode/skills"), tool = base.appendingPathComponent("home/.config/opencode/skills")
    for d in [depot, dev, deep] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
    try fm.createSymbolicLink(atPath: base.appendingPathComponent("home/.config").path, withDestinationPath: base.appendingPathComponent("dotfiles/deep/config").path)
    try fm.createSymbolicLink(atPath: depot.appendingPathComponent("my-skill").path, withDestinationPath: dev.path)
    let roots = [Root(tool: "opencode", url: tool)]
    let plan = LinkOps.planExpose(skillDir: "my-skill", depot: depot, roots: roots)
    #expect(plan.steps.count == 1 && plan.steps[0].target?.hasSuffix(".agents/skills/my-skill") == true)   // pelo deposito, nao direto em code/
    let r = LinkOps.apply(plan, allowed: roots, depot: depot)
    #expect(r.applied.count == 1 && r.refused.isEmpty)
    #expect(tool.appendingPathComponent("my-skill").resolvingSymlinksInPath().path == dev.path)
}

/// Revisao 10, Codex 10: raiz de ferramenta que e atalho QUEBRADO (volume desmontado) nao some antes do scanner: vira ilegivel
/// (o scan aborta e mantem o ultimo inventario) em vez de tirar as exposicoes dela sem aviso. Vale para projeto tambem.
@Test func brokenLinkToolRootIsUnreadableNotAbsent() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("brokenroot-\(UUID().uuidString)")
    try fm.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    let gone = home.appendingPathComponent("volume-desmontado/skills")
    try fm.createSymbolicLink(at: home.appendingPathComponent(".claude/skills"), withDestinationURL: gone)
    let roots = Harnesses.roots(home: home, env: [:]).filter { $0.tool == "claude-code" }
    #expect(roots.count == 1)
    #expect(SkillScanner.inspect(roots, hash: false).unreadable.map(\.tool) == ["claude-code"])
    let proj = home.appendingPathComponent("proj")
    try fm.createDirectory(at: proj.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: proj.appendingPathComponent(".claude/skills"), withDestinationURL: gone)
    #expect(Harnesses.projectRoots(proj).contains { $0.tool == "claude-code" })
    // revisao 11 (P-17, Codex+Gemini): o atalho quebrado e um ANCESTRAL (`~/.codex`, `~/.config` -> volume desmontado)
    try fm.createSymbolicLink(at: home.appendingPathComponent(".config"), withDestinationURL: home.appendingPathComponent("volume-desmontado/config"))
    let oc = Harnesses.roots(home: home, env: [:]).filter { $0.tool == "opencode" }
    #expect(oc.count == 1)
    #expect(SkillScanner.inspect(oc, hash: false).unreadable.map(\.tool) == ["opencode"])
    // pasta simplesmente ausente (sem atalho quebrado no caminho) continua "nao instalada"
    #expect(!Harnesses.present(home.appendingPathComponent("nada/skills"), fm))
}

/// Revisao 10, Grok 11: o macOS recusar o atalho (pasta sem escrita) e "sem permissao", nao "ja existe".
@Test func linkRefusedByPermissionSaysDenied() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("deny-\(UUID().uuidString)").resolvingSymlinksInPath()
    let depot = base.appendingPathComponent(".agents/skills"), tool = base.appendingPathComponent(".opencode/skills")
    for d in [depot.appendingPathComponent("my-skill"), tool] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path); try? fm.removeItem(at: base) }
    let roots = [Root(tool: "opencode", url: tool)]
    let plan = LinkOps.planExpose(skillDir: "my-skill", depot: depot, roots: roots)
    #expect(plan.steps.count == 1)
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tool.path)
    let r = LinkOps.apply(plan, allowed: roots, depot: depot)
    #expect(r.applied.isEmpty && r.refused.map(\.why) == [.denied])
}
