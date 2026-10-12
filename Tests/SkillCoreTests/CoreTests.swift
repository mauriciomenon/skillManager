import Foundation
import Testing
@testable import SkillCore

/// Foco: regressoes e erros crassos nos caminhos que escrevem em arquivos de terceiros e no banco.
private func tmp() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("sm-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

@Test func lintCatchesBadNames() {
    let l = Lint()
    #expect(l.check(name: "ok-name", dirName: "ok-name", description: "x").isEmpty)
    #expect(l.check(name: "Bad_Name", dirName: "Bad_Name", description: "x").map(\.code).contains("BAD_NAME"))
    #expect(l.check(name: "a", dirName: "b", description: "x").map(\.code).contains("NAME_MISMATCH"))
    #expect(l.check(name: String(repeating: "a", count: 65), dirName: "a", description: "x").map(\.code).contains("NAME_TOO_LONG"))
    #expect(l.check(name: "a", dirName: "a", description: "").map(\.code).contains("NO_DESCRIPTION"))
}

@Test func frontmatterMultiline() {
    let r = Frontmatter.parse("---\nname: foo\ndescription: >\n  uma linha\n  outra\n---\ncorpo")
    #expect(r.fields["name"] == "foo")
    #expect(r.fields["description"] == "uma linha outra")
    #expect(r.body == "corpo")
}

@Test func searchRegexAndFuzzy() {
    let items = ["git-guardrails", "grill-me", "python-testing"]
    #expect(Search.run(items, query: "^py", mode: .regex) == ["python-testing"])
    #expect(Search.run(items, query: "gg", mode: .fuzzy(tolerance: 0.9)).first == "git-guardrails")
    #expect(Search.run(items, query: "zzz", mode: .fuzzy(tolerance: 0.5)).isEmpty)
    #expect(Search.run(items, query: "(", mode: .regex).isEmpty) // regex invalida nao explode
}

@Test func backupPrunesAndEditsSafely() throws {
    let dir = tmp(), file = dir.appendingPathComponent("f.json")
    try Data("{}".utf8).write(to: file)
    let b = Backup(root: dir.appendingPathComponent("bk"), keep: 2)
    for i in 0..<4 { try b.snapshot([file], reason: "t", now: Date(timeIntervalSince1970: Double(1_700_000_000 + i * 60))) }
    #expect(try b.list().count == 2)
    try b.safeEdit(file) { _ in Data("{\"a\":1}".utf8) }
    #expect(try String(contentsOf: file, encoding: .utf8) == "{\"a\":1}")
    #expect(try b.list().count == 2) // prune manteve o limite
}

@Test func dailyBackupRespectsInterval() throws {
    let dir = tmp(), file = dir.appendingPathComponent("f")
    try Data("x".utf8).write(to: file)
    let b = Backup(root: dir.appendingPathComponent("bk"), keep: 5, interval: 86_400)
    let t0 = Date()
    #expect(try b.dailyIfDue([file], now: t0) != nil)
    #expect(try b.dailyIfDue([file], now: t0.addingTimeInterval(3600)) == nil)
    #expect(try b.dailyIfDue([file], now: t0.addingTimeInterval(90_000)) != nil)
}

@Test func lockRepairRemovesOnlyOrphansAndKeepsUnknownFields() throws {
    let dir = tmp(), skills = dir.appendingPathComponent("skills"), lock = dir.appendingPathComponent("lock.json")
    try FileManager.default.createDirectory(at: skills.appendingPathComponent("alive"), withIntermediateDirectories: true)
    try Data(#"{"version":3,"extra":"keep","skills":{"alive":{"source":"a/b"},"gone":{"source":"c/d"}}}"#.utf8).write(to: lock)
    let lf = LockFile(url: lock, skillsDir: skills)
    #expect(try lf.drift().orphanEntries == ["gone"])
    #expect(try lf.repairOrphans(backup: Backup(root: dir.appendingPathComponent("bk"))) == ["gone"])
    let after = try JSONSerialization.jsonObject(with: Data(contentsOf: lock)) as! [String: Any]
    #expect(after["extra"] as? String == "keep")
    #expect((after["skills"] as! [String: Any]).keys.sorted() == ["alive"])
}

@Test func depotUnreadableOrMassLossNeverWipesLock() throws {
    let dir = tmp(), lock = dir.appendingPathComponent("l.json")
    try Data(#"{"version":3,"skills":{"a":{},"b":{},"c":{},"d":{}}}"#.utf8).write(to: lock)
    let bk = Backup(root: dir.appendingPathComponent("bk"))
    // deposito inexistente/ilegivel: propaga erro (antes virava "tudo orfao" e apagava o lock)
    let gone = LockFile(url: lock, skillsDir: dir.appendingPathComponent("nope"))
    #expect(throws: (any Error).self) { try gone.repairOrphans(backup: bk) }
    // deposito existe mas vazio com lock cheio = incidente: recusa podar
    let empty = dir.appendingPathComponent("empty"); try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    #expect(throws: LockFile.LockError.massLoss(orphans: 4, of: 4)) { try LockFile(url: lock, skillsDir: empty).repairOrphans(backup: bk) }
    #expect(try LockFile(url: lock, skillsDir: empty).entries().count == 4) // lock intacto
}

@Test func backupIsUniqueClampedAndFollowsSymlinks() throws {
    let dir = tmp(), real = dir.appendingPathComponent("real.json"), link = dir.appendingPathComponent("link.json")
    try Data("{\"v\":1}".utf8).write(to: real)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    let b = Backup(root: dir.appendingPathComponent("bk"), keep: 0) // 0 vira 1: nunca poda o backup recem-feito
    #expect(b.keep == 1)
    let t = Date()
    let s1 = try b.snapshot([link], reason: "../x y", now: t), s2 = try b.snapshot([link], reason: "../x y", now: t)
    #expect(s1 != s2)                                          // mesmo segundo nao colide
    #expect(s1.deletingLastPathComponent().path == b.root.path) // reason nao escapa do root
    let saved = try FileManager.default.subpathsOfDirectory(atPath: s2.path).first { $0.hasSuffix("link.json") }
    #expect(try Data(contentsOf: s2.appendingPathComponent(saved!)) == Data("{\"v\":1}".utf8)) // bytes, nao symlink
}

/// Teste decisivo do roadmap: o lock some/corrompe e ainda sabemos origens, ausencias e historico.
@Test func evidenceSurvivesLockLossAndThemesSurviveRescan() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("skills"), lockURL = dir.appendingPathComponent("lock.json")
    for n in ["a", "b"] {
        let d = depot.appendingPathComponent(n); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let plugin = dir.appendingPathComponent("plugins/skills/a") // homonimo de "a" no deposito
    try FileManager.default.createDirectory(at: plugin, withIntermediateDirectories: true)
    try Data("---\nname: a\ndescription: d\n---\n".utf8).write(to: plugin.appendingPathComponent("SKILL.md"))
    try Data(#"{"version":3,"extra":1,"skills":{"a":{"source":"o/a","skillFolderHash":"h1","ref":"x"},"b":{"source":"o/b","skillFolderHash":"h2"}}}"#.utf8).write(to: lockURL)
    let lf = LockFile(url: lockURL, skillsDir: depot)
    let infos = Scanner.scan([Root(tool: "agents", url: depot), Root(tool: "claude-plugin", url: plugin.deletingLastPathComponent(), kind: .plugin)])
    let db = try Database(path: ":memory:")
    let snap = try lf.snapshot()
    let e = try lf.entries()
    try await db.ingest(infos, origins: e.compactMapValues { $0["source"] as? String }, hashes: e.compactMapValues { $0["skillFolderHash"] as? String }, lock: snap)
    var rows = try await db.skills()
    #expect(rows.first { $0["tool"]?.string == "claude-plugin" }?["origin"] == .null) // homonimo de plugin NAO herda origem
    #expect(rows.first { $0["tool"]?.string == "agents" && $0["name"]?.string == "a" }?["origin"]?.string == "o/a")
    #expect(try await db.setting("lock_count") == "2")                                  // atomico com o ingest

    try await db.exec("UPDATE skill SET theme='gruvbox' WHERE name='b'")
    try Data("{corrompido".utf8).write(to: lockURL)                                      // incidente: lock corrompido
    #expect(lf.integrity() == .invalid)
    let k = try await db.knownProvenance()                                              // evidencia continua la
    #expect(k.origins["b"] == "o/b" && k.hashes["a"] == "h1")
    try await db.ingest(infos, origins: k.origins, hashes: k.hashes)                     // scan SEM lock valido
    rows = try await db.skills()
    #expect(rows.first { $0["name"]?.string == "b" }?["origin"]?.string == "o/b")        // origem mantida
    #expect(rows.first { $0["name"]?.string == "b" }?["theme"]?.string == "gruvbox")     // tema sobreviveu ao re-scan
    #expect(try await db.query("SELECT entry_json FROM lock_evidence WHERE name='a'").first?["entry_json"]?.string?.contains("\"ref\":\"x\"") == true) // campos extras guardados

    // lock volta sem "b": evidencia NAO e apagada, "b" aparece como perdido do lock
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a"}}}"#.utf8).write(to: lockURL)
    try await db.ingest(infos, origins: ["a": "o/a"], lock: try lf.snapshot())
    #expect(try await db.lostFromLock() == ["b"])
    #expect(try await db.knownProvenance().origins["b"] == "o/b")

    try await db.recordRecovery(kind: "restore", skill: "b", source: "/x", dest: "/y", result: "ok")
    try await db.log("info", "ciclico", cap: 1); try await db.log("info", "ciclico2", cap: 1)
    #expect(try await db.recoveries().count == 1)                                       // historico duravel, independente do log ciclico
}

/// Padrao: global + symlink. Projeto pode ter copia real. Skill restrita (ex.: clawness = so claude) exposta em outra ferramenta e sinalizada.
@Test func exposuresKeepScopeModeAndFlagIncompatibleTools() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("agents/skills"), codex = dir.appendingPathComponent("codex/skills")
    let claude = dir.appendingPathComponent("claude/skills"), proj = dir.appendingPathComponent("proj/.claude/skills")
    for n in ["clawness", "plain"] {
        let d = depot.appendingPathComponent(n); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    for r in [codex, claude, proj] { try FileManager.default.createDirectory(at: r, withIntermediateDirectories: true) }
    for n in ["clawness", "plain"] {   // global por symlink (padrao)
        try FileManager.default.createSymbolicLink(at: claude.appendingPathComponent(n), withDestinationURL: depot.appendingPathComponent(n))
    }
    try FileManager.default.createSymbolicLink(at: codex.appendingPathComponent("clawness"), withDestinationURL: depot.appendingPathComponent("clawness"))
    try FileManager.default.copyItem(at: depot.appendingPathComponent("plain"), to: proj.appendingPathComponent("plain")) // copia real no projeto
    let roots = [Root(tool: "agents", url: depot), Root(tool: "claude", url: claude), Root(tool: "codex", url: codex),
                 Root(tool: "claude", url: proj, scope: "project", projectRoot: dir.appendingPathComponent("proj").path)]
    let db = try Database(path: ":memory:")
    try await db.ingest(Scanner.scan(roots), origins: [:], exposures: Scanner.exposures(roots))
    try await db.setCompat("clawness", tools: ["claude"])
    let bad = try await db.incompatibleExposures()
    #expect(bad.map { $0["tool"]?.string } == ["codex"])                                  // clawness no codex = indevido
    #expect(bad.first?["mode"]?.string == "symlink")
    let proj1 = try await db.exposures(of: "plain", scope: "project")
    #expect(proj1.count == 1 && proj1[0]["mode"]?.string == "real" && proj1[0]["project_root"]?.string != nil)
    #expect(try await db.exposures(of: "plain", scope: "global").count == 2)               // agents(real) + claude(symlink)
    #expect(try await db.exposures(of: "plain").count == 3)                                // dedupe de inventario NAO perde exposicoes
    try await db.setCompat("clawness", tools: nil)
    #expect(try await db.incompatibleExposures().isEmpty)
}

@Test func snapshotFailsLoudlyOnMissingOrEmpty() throws {
    let dir = tmp(), b = Backup(root: dir.appendingPathComponent("bk"))
    #expect(throws: Backup.BackupError.self) { try b.snapshot([], reason: "t") }
    #expect(throws: Backup.BackupError.self) { try b.snapshot([dir.appendingPathComponent("nope")], reason: "t") }
    #expect(try b.list().isEmpty) // nenhum snapshot fantasma
}

@Test func safeEditRefusesWhenFileChangedMeanwhile() throws {
    let dir = tmp(), f = dir.appendingPathComponent("f.json")
    try Data("old".utf8).write(to: f)
    let b = Backup(root: dir.appendingPathComponent("bk"))
    #expect(throws: Backup.BackupError.self) {
        try b.safeEdit(f) { _ in try Data("intruso".utf8).write(to: f); return Data("new".utf8) } // outro processo escreve no meio
    }
    #expect(try String(contentsOf: f, encoding: .utf8) == "intruso") // nao sobrescrevemos o escritor concorrente
}

@Test func unreadableRootIsReportedButMissingIsNot() throws {
    let dir = tmp(), locked = dir.appendingPathComponent("locked")
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    let r = Scanner.unreadable([Root(tool: "a", url: locked), Root(tool: "b", url: dir.appendingPathComponent("absent"))])
    #expect(r.map(\.tool) == ["a"])
}

@Test func lockPathHonorsXDG() {
    #expect(LockFile.standard(env: ["XDG_STATE_HOME": "/x/state"]).url.path == "/x/state/skills/.skill-lock.json")
    #expect(LockFile.standard(env: [:]).url.path.hasSuffix("/.agents/.skill-lock.json"))
}

@Test func lockIntegrityGuard() throws {
    let dir = tmp(), lock = dir.appendingPathComponent("l.json")
    let lf = LockFile(url: lock, skillsDir: dir)
    #expect(lf.integrity() == .missing)
    try Data("{oops".utf8).write(to: lock); #expect(lf.integrity() == .invalid)
    try Data(#"{"version":2,"skills":{}}"#.utf8).write(to: lock); #expect(lf.integrity() == .oldVersion(2))
    try Data(#"{"version":3,"skills":{"a":{}}}"#.utf8).write(to: lock)
    try Data(#"{"version":4,"skills":{"a":{}}}"#.utf8).write(to: lock); #expect(lf.integrity() == .newerVersion(4))
    try Data(#"{"version":3,"skills":{"a":{}}}"#.utf8).write(to: lock)
    #expect(lf.integrity() == .ok(count: 1))
    #expect(lf.integrity(previousCount: 40) == .shrunk(from: 40, to: 1)) // o incidente de 12/10
}

@Test func scanDedupesSymlinkedRootAndFindsPlugins() throws {
    let dir = tmp(), store = dir.appendingPathComponent("agents/skills")
    let s = store.appendingPathComponent("a")
    try FileManager.default.createDirectory(at: s, withIntermediateDirectories: true)
    try Data("---\nname: a\ndescription: d\n---\n".utf8).write(to: s.appendingPathComponent("SKILL.md"))
    let alias = dir.appendingPathComponent("claude-skills") // ~/.claude/skills -> ~/.agents/skills
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: store)
    let pluginSkills = dir.appendingPathComponent("plugins/cache/m/p/1.0/skills/b")
    try FileManager.default.createDirectory(at: pluginSkills, withIntermediateDirectories: true)
    try Data("---\nname: b\ndescription: d\n---\n".utf8).write(to: pluginSkills.appendingPathComponent("SKILL.md"))
    let roots = [Root(tool: "agents", url: store), Root(tool: "claude", url: alias)] + Scanner.pluginRoots(under: dir.appendingPathComponent("plugins"))
    let infos = Scanner.scan(roots)
    #expect(infos.map(\.name).sorted() == ["a", "b"]) // "a" nao duplica
    #expect(infos.first { $0.name == "b" }?.kind == .plugin)
    #expect(infos.first { $0.name == "a" }?.kind == .pure)
}

@Test func scanDetectsBrokenSymlinkAndIngests() async throws {
    let dir = tmp(), root = dir.appendingPathComponent("skills")
    let good = root.appendingPathComponent("good")
    try FileManager.default.createDirectory(at: good, withIntermediateDirectories: true)
    try Data("---\nname: good\ndescription: ok\n---\nbody".utf8).write(to: good.appendingPathComponent("SKILL.md"))
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dead"), withDestinationURL: dir.appendingPathComponent("nope"))
    let infos = Scanner.scan([Root(tool: "agents", url: root)])
    #expect(infos.count == 2)
    #expect(infos.first { $0.dirName == "dead" }?.issues.map(\.code) == ["BROKEN_LINK"])
    let db = try Database(path: ":memory:")
    try await db.ingest(infos, origins: ["good": "me/repo"])
    let rows = try await db.skills()
    #expect(rows.count == 2)
    #expect(try await db.history().first?["broken"]?.int == 1)
    try await db.log("info", "x", cap: 1)
    try await db.log("info", "y", cap: 1)
    #expect(try await db.recentLog().count <= 2) // anel ciclico
}
