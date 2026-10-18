import Foundation
import SQLite3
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
    #expect(try b.list().count == 3) // limite POR MOTIVO: 2 de "t" + 1 de "edit"
    // caca de 15/10 (P1): edicoes nao podam o backup diario do lock nem o impedem de ser refeito
    let lock = Backup(root: dir.appendingPathComponent("bk2"), keep: 2, interval: 600)
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    _ = try lock.dailyIfDue([file], now: t0)
    for i in 0..<5 { try lock.snapshot([file], reason: "skill-md-whole", now: t0.addingTimeInterval(Double(i + 1))) }
    #expect(try lock.list().filter { Backup.reason(of: $0.url) == "auto" }.count == 1)
    #expect(try lock.dailyIfDue([file], now: t0.addingTimeInterval(700)) != nil)   // venceu: o ultimo diario e de 700 s atras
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
    #expect(try lf.repairOrphans(approved: [], backup: Backup(root: dir.appendingPathComponent("bk"))).isEmpty) // sem aprovacao: nada
    #expect(try lf.repairOrphans(approved: ["gone"], backup: Backup(root: dir.appendingPathComponent("bk"))) == ["gone"])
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
    #expect(throws: (any Error).self) { try gone.repairOrphans(approved: ["a", "b", "c", "d"], backup: bk) }
    // deposito existe mas vazio com lock cheio = incidente: recusa podar
    let empty = dir.appendingPathComponent("empty"); try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    #expect(throws: LockFile.LockError.massLoss(orphans: 4, of: 4)) { try LockFile(url: lock, skillsDir: empty).repairOrphans(approved: ["a", "b", "c", "d"], backup: bk) }
    #expect(try LockFile(url: lock, skillsDir: empty).entries().count == 4) // lock intacto
    // lock PEQUENO (<4) 100% orfao tambem nao e podado (achado omp: antes virava {"skills":{}})
    let small = dir.appendingPathComponent("small.json")
    try Data(#"{"version":3,"skills":{"a":{},"b":{}}}"#.utf8).write(to: small)
    #expect(throws: LockFile.LockError.massLoss(orphans: 2, of: 2)) { try LockFile(url: small, skillsDir: empty).repairOrphans(approved: ["a", "b"], backup: bk) }
}

/// Achado omp (ALTA): entrada nao-objeto fazia entries() devolver [:] e snapshot() envenenar a evidencia.
@Test func malformedLockEntryIsInvalidNotEmpty() throws {
    let dir = tmp(), lock = dir.appendingPathComponent("l.json")
    try Data(#"{"version":3,"skills":{"a":[1,2],"b":{"source":"o/b"}}}"#.utf8).write(to: lock)
    let lf = LockFile(url: lock, skillsDir: dir)
    #expect(lf.integrity() == .invalid)
    #expect(throws: LockFile.LockError.malformedEntry("a")) { try lf.entries() }
    #expect(throws: (any Error).self) { try lf.snapshot() }
    // lock gigante vira invalido sem ser parseado
    let big = dir.appendingPathComponent("big.json")
    FileManager.default.createFile(atPath: big.path, contents: Data(count: LockFile.maxBytes + 1))
    #expect(LockFile(url: big, skillsDir: dir).integrity() == .invalid)
}

/// Achados Codex/Grok/Muse: chaves e entradas do lock sao entrada NAO confiavel.
@Test func lockValidationRejectsHostileKeysAndEntries() throws {
    let dir = tmp(), lock = dir.appendingPathComponent("l.json")
    func put(_ s: String) throws { try Data(s.utf8).write(to: lock) }
    let lf = LockFile(url: lock, skillsDir: dir)
    try put(#"{"version":3,"skills":{"a\u0000x":{"source":"o/a"}}}"#); #expect(lf.integrity() == .invalid)       // NUL
    try put(#"{"version":3,"skills":{"a/b":{"source":"o/a"}}}"#);       #expect(lf.integrity() == .invalid)       // '/'
    try put(#"{"version":3,"skills":{"":{"source":"o/a"}}}"#);          #expect(lf.integrity() == .invalid)       // vazia
    try put(#"{"version":3,"skills":{"..":{"source":"o/a"}}}"#);        #expect(lf.integrity() == .invalid)       // '..'
    try put(#"{"version":3,"skills":{"a\nb":{"source":"o/a"}}}"#);      #expect(lf.integrity() == .invalid)       // controle
    try put(#"{"version":3,"skills":{"a":{"source":123}}}"#);           #expect(lf.integrity() == .invalid)       // tipo errado
    try put(#"{"version":3,"skills":{"a":"texto"}}"#);                  #expect(lf.integrity() == .invalid)       // nao era NSException/crash
    try put(#"{"version":3,"skills":{"\#(String(repeating: "k", count: 200))":{}}}"#); #expect(lf.integrity() == .invalid)
    try put(#"{"version":3,"skills":{"a":{"source":"\#(String(repeating: "x", count: 70_000))"}}}"#); #expect(lf.integrity() == .invalid)
    let link = dir.appendingPathComponent("link.json")           // symlink para algo que nao e arquivo regular
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/dev/null"))
    #expect(LockFile(url: link, skillsDir: dir).integrity() == .invalid)
    try put(#"{"version":3,"skills":{"a":{"source":"o/a","skillFolderHash":"h","ref":"r"}}}"#)
    let insp = lf.inspect()                                            // leitura unica: tudo dos mesmos bytes
    #expect(insp.integrity == .ok(count: 1) && insp.origins == ["a": "o/a"] && insp.hashes == ["a": "h"] && insp.snapshot?.entries.count == 1)
}

@Test func evidenceNotOverwrittenByEmptyEntryAndNulNeverCollides() async throws {
    let db = try Database(path: ":memory:")
    let good = LockFile.Snapshot(version: 3, entries: ["a": #"{"source":"o/a","skillFolderHash":"h1"}"#])
    try await db.ingest([], origins: [:], lock: good, exposures: [])   // ingest vazio so e recusado se ja houver inventario
    try await db.ingest([], origins: [:], lock: LockFile.Snapshot(version: 3, entries: ["a": "{}"]))       // entrada degradada
    #expect(try await db.knownProvenance().origins["a"] == "o/a")      // ultima evidencia BOA mantida
    // NUL: texto com NUL e gravado inteiro (nao truncado para "a" colidindo com a chave legitima)
    try await db.set("a\u{0}x", "1")
    let plain = try await db.setting("a"), withNul = try await db.setting("a\u{0}x")
    #expect(plain == nil && withNul == "1")
}

@Test func provenanceReachesPureCopiesWhenDepotLostSkillButNeverPlugins() async throws {
    let dir = tmp(), claude = dir.appendingPathComponent("claude/skills"), plug = dir.appendingPathComponent("plug/skills")
    for r in [claude, plug] {
        let d = r.appendingPathComponent("foo"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: foo\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let db = try Database(path: ":memory:")
    // deposito 'agents' nao tem foo (incidente): a copia pura em claude herda a origem; a de plugin nao
    try await db.ingest(SkillScanner.scan([Root(tool: "claude", url: claude), Root(tool: "claude-plugin", url: plug, kind: .plugin)]),
                        origins: ["foo": "o/foo"], hashes: ["foo": "h"])
    let rows = try await db.skills()
    #expect(rows.first { $0["tool"]?.string == "claude" }?["origin"]?.string == "o/foo")
    #expect(rows.first { $0["tool"]?.string == "claude-plugin" }?["origin"] == .null)
}

@Test func driftCountsOnlyDirectoriesAndRepairRevalidatesAbsence() throws {
    let dir = tmp(), depot = dir.appendingPathComponent("skills"), lock = dir.appendingPathComponent("l.json")
    try FileManager.default.createDirectory(at: depot.appendingPathComponent("alive"), withIntermediateDirectories: true)
    try Data("lixo".utf8).write(to: depot.appendingPathComponent("arquivo-solto.txt"))
    try Data(#"{"version":3,"skills":{"alive":{},"a":{},"b":{},"c":{},"gone":{}}}"#.utf8).write(to: lock)
    let lf = LockFile(url: lock, skillsDir: depot)
    #expect(try lf.drift().unmanaged.isEmpty)                       // arquivo solto nao vira "skill nao gerenciada"
    #expect(try lf.drift().orphanEntries == ["a", "b", "c", "gone"])
    // reinstalacao concorrente entre o calculo dos orfaos e a escrita: a entrada de "gone" NAO e removida se a pasta voltou
    try FileManager.default.createDirectory(at: depot.appendingPathComponent("gone"), withIntermediateDirectories: true)
    #expect(try lf.repairOrphans(approved: ["gone"], backup: Backup(root: dir.appendingPathComponent("bk"))).isEmpty)
}

@Test func databaseReopensAndKeepsEvidenceAcrossRuns() async throws {
    let path = tmp().appendingPathComponent("db/skills.db").path
    do {
        let db = try Database(path: path)
        try await db.ingest([], origins: [:], lock: LockFile.Snapshot(version: 3, entries: ["a": #"{"source":"o/a"}"#]))
        try await db.recordRecovery(kind: "restore", skill: "a", result: "ok")
    }
    let db2 = try Database(path: path)                              // reabre: migracao idempotente, dados persistem
    #expect(try await db2.knownProvenance().origins["a"] == "o/a")
    #expect(try await db2.recoveries().count == 1)
    #expect(try await db2.lastKnownLockCount() == 1)                // baseline cai na evidencia quando nao ha lock_count
}

/// A sequencia que antes vivia so na UI: agora e testada. Fixture do incidente: depositos/locks ruins nao apagam nada.
private func skillDir(_ root: URL, _ n: String) throws {
    let d = root.appendingPathComponent(n); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
}

@Test func applyScanOrderAbortsOnUnreadableAndSuspectLockNeverWritesEvidence() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("skills"), lockURL = dir.appendingPathComponent("l.json")
    try skillDir(depot, "a"); try skillDir(depot, "b")
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a","skillFolderHash":"h1"},"b":{"source":"o/b","skillFolderHash":"h2"}}}"#.utf8).write(to: lockURL)
    let lf = LockFile(url: lockURL, skillsDir: depot), db = try Database(path: ":memory:")
    let roots = [Root(tool: "agents", url: depot, required: true)]
    // 1) lock ok -> aplicado + evidencia + baseline
    #expect(try await db.applyScan(SkillScanner.inspect(roots), lock: lf.inspect()) == .applied(count: 2))
    #expect(try await db.lastKnownLockCount() == 2)
    // 2) root ilegivel + lock BOM -> aborta e nao toca em NADA (inventario, evidencia, baseline)
    let gone = [Root(tool: "agents", url: dir.appendingPathComponent("sumiu"), required: true)]
    let out = try await db.applyScan(SkillScanner.inspect(gone), lock: lf.inspect())
    guard case .aborted = out else { Issue.record("deveria abortar: \(out)"); return }
    #expect(try await db.skills().count == 2)
    // 3) lock corrompido -> inventario do disco aplicado, origem vem da evidencia, evidencia/baseline intactas
    try Data("{lixo".utf8).write(to: lockURL)
    let sus = try await db.applyScan(SkillScanner.inspect(roots), lock: lf.inspect())
    #expect(sus == .suspectLock(.invalid, count: 2))
    #expect(try await db.skills().first { $0["name"]?.string == "a" }?["origin"]?.string == "o/a")
    #expect(try await db.lastKnownLockCount() == 2)
    // 4) lock esvaziado (baseline 2 > 0) e shrunk, nao ".ok vazio"
    try Data(#"{"version":3,"skills":{}}"#.utf8).write(to: lockURL)
    #expect(lf.inspect(previousCount: 2).integrity == .shrunk(from: 2, to: 0))
}

@Test func evidenceDegradationKeptAndOriginFilledFromEvidenceForEmptyEntry() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("skills"), lockURL = dir.appendingPathComponent("l.json")
    try skillDir(depot, "a")
    let lf = LockFile(url: lockURL, skillsDir: depot), db = try Database(path: ":memory:")
    let roots = [Root(tool: "agents", url: depot, required: true)]
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a","skillFolderHash":"h1","ref":"x"}}}"#.utf8).write(to: lockURL)
    _ = try await db.applyScan(SkillScanner.inspect(roots), lock: lf.inspect())
    // lock editado: `a` perdeu hash e ref (source continua) e depois virou `{}`
    for degraded in [#"{"source":"o/a"}"#, #"{"source":" ","skillFolderHash":""}"#, "{}"] {
        try Data(#"{"version":3,"skills":{"a":\#(degraded)}}"#.utf8).write(to: lockURL)
        _ = try await db.applyScan(SkillScanner.inspect(roots), lock: lf.inspect())
        let prov = try await db.knownProvenance()
        #expect(prov.hashes["a"] == "h1")                                             // evidencia boa nao foi degradada
        let row = try await db.skills().first
        #expect(row?["origin"]?.string == "o/a" && row?["folder_hash"]?.string == "h1") // e a tela continua mostrando origem/hash
    }
}

@Test func folderHashOnlyForDepotAndInventoryShrinkRefused() async throws {
    let dir = tmp(), codex = dir.appendingPathComponent("codex/skills")
    try skillDir(codex, "foo")    // copia pura homonima fora do deposito
    let db = try Database(path: ":memory:")
    try await db.ingest(SkillScanner.scan([Root(tool: "codex", url: codex)]), origins: ["foo": "o/foo"], hashes: ["foo": "treeSHA"])
    let r = try await db.skills().first
    // copia pura herdada (deposito perdeu a skill): recebe origem E o hash do lock, mas so e `verified` se o conteudo local o reproduz
    #expect(r?["origin"]?.string == "o/foo" && r?["folder_hash"]?.string == "treeSHA" && r?["verified"]?.int == 0)
    // encolhimento >50% de inventario (>=10) recusado sem confirmacao
    let big = dir.appendingPathComponent("big")
    for i in 0..<12 { try skillDir(big, "s\(i)") }
    let db2 = try Database(path: ":memory:")
    try await db2.ingest(SkillScanner.scan([Root(tool: "agents", url: big)]), origins: [:])
    await #expect(throws: ScanRefused.shrink(from: 12, to: 3)) { try await db2.ingest(Array(SkillScanner.scan([Root(tool: "agents", url: big)]).prefix(3)), origins: [:]) }
    try await db2.ingest(Array(SkillScanner.scan([Root(tool: "agents", url: big)]).prefix(3)), origins: [:], shrinkApprovedTo: 3)
    #expect(try await db2.skillCount() == 3)
}

@Test func unreadablePluginBaseAndLockPermissionAreReportedNotHidden() throws {
    let dir = tmp(), base = dir.appendingPathComponent("plugins")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: base.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.path) }
    #expect(SkillScanner.inspect(SkillScanner.pluginRoots(under: base)).unreadable.count == 1)   // nao vira "nenhum plugin"
    let lock = dir.appendingPathComponent("l.json")
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a"}}}"#.utf8).write(to: lock)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lock.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lock.path) }
    #expect(LockFile(url: lock, skillsDir: dir).inspect().integrity == .unreadable)              // nao e "corrompido": nao restaurar por cima
}

@Test func repairNeverWritesEmptyLockWhenFileChangedShape() throws {
    let dir = tmp(), depot = dir.appendingPathComponent("skills"), lock = dir.appendingPathComponent("l.json")
    try FileManager.default.createDirectory(at: depot.appendingPathComponent("ok"), withIntermediateDirectories: true)
    try Data(#"{"version":3,"skills":{"ok":{},"a":{},"b":{},"c":{},"gone":{}}}"#.utf8).write(to: lock)
    let lf = LockFile(url: lock, skillsDir: depot)
    // o transform recebe um lock cujo "skills" virou array no meio da operacao: deve LANCAR e nao gravar {}
    let b = Backup(root: dir.appendingPathComponent("bk"))
    #expect(throws: LockFile.LockError.malformedEntry("skills")) {
        try b.safeEdit(lock) { _ in
            guard var root = try JSONSerialization.jsonObject(with: Data(#"{"version":3,"skills":[1]}"#.utf8)) as? [String: Any],
                  var _ = root["skills"] as? [String: Any] else { throw LockFile.LockError.malformedEntry("skills") }
            root["x"] = 1; return Data()
        }
    }
    _ = lf
    #expect(try String(contentsOf: lock, encoding: .utf8).contains("gone"))  // arquivo intacto
}

private func git(_ args: [String], in dir: URL) throws -> String {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = args; p.currentDirectoryURL = dir; p.standardOutput = out; p.standardError = Pipe()
    try p.run(); p.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Oraculo: o proprio git. Cobre arquivo, executavel, subpasta, symlink, pasta vazia (ignorada) e a regra de ordenacao de trees.
@Test func gitTreeShaMatchesRealGit() throws {
    let dir = tmp(), fm = FileManager.default
    try Data("ola\n".utf8).write(to: dir.appendingPathComponent("a.txt"))
    try Data("#!/bin/sh\n".utf8).write(to: dir.appendingPathComponent("run.sh"))
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appendingPathComponent("run.sh").path)
    try fm.createDirectory(at: dir.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
    try Data("b".utf8).write(to: dir.appendingPathComponent("sub/b.txt"))
    try Data("c".utf8).write(to: dir.appendingPathComponent("sub/deep/c.txt"))
    try Data("x".utf8).write(to: dir.appendingPathComponent("sub.txt"))      // 'sub.txt' vs pasta 'sub': ordem de tree usa 'sub/'
    try fm.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: URL(fileURLWithPath: "a.txt"))
    try fm.createDirectory(at: dir.appendingPathComponent("vazia"), withIntermediateDirectories: true)
    _ = try git(["init", "-q"], in: dir); _ = try git(["add", "-A"], in: dir)
    #expect(try GitTree.sha(of: dir) == (try git(["write-tree"], in: dir)))
    #expect(try GitTree.sha(of: dir.appendingPathComponent("vazia")) == nil)
    #expect(throws: GitTree.HashError.self) { try GitTree.sha(of: dir, maxBytes: 3) }  // acima do limite: erro, nunca hash parcial
}

@Test func copyDetectionVerifiedFlagInheritedOriginAndThemeByKind() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("agents/skills"), claude = dir.appendingPathComponent("claude/skills")
    try skillDir(depot, "x"); try skillDir(depot, "y")
    try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: depot.appendingPathComponent("x"), to: claude.appendingPathComponent("x"))   // copia identica
    try FileManager.default.copyItem(at: depot.appendingPathComponent("y"), to: claude.appendingPathComponent("y"))
    try Data("alterado".utf8).write(to: claude.appendingPathComponent("y/extra.txt"))                                 // copia divergente
    let roots = [Root(tool: "agents", url: depot, required: true), Root(tool: "claude", url: claude)]
    let r = SkillScanner.inspect(roots)
    func mode(_ tool: String, _ d: String) -> String? { r.exposures.first { $0.tool == tool && $0.skillDir == d }?.mode }
    #expect(mode("agents", "x") == "real" && mode("claude", "x") == "copy" && mode("claude", "y") == "real")
    // verified: hash do lock == tree SHA local do deposito
    let xHash = try #require(try GitTree.sha(of: depot.appendingPathComponent("x")))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: ["x": "o/x", "y": "o/y"], hashes: ["x": xHash, "y": "hashDiferente"], exposures: r.exposures)
    let rows = try await db.skills()
    #expect(rows.first { $0["name"]?.string == "x" && $0["tool"]?.string == "agents" }?["verified"]?.int == 1)
    #expect(rows.first { $0["name"]?.string == "y" && $0["tool"]?.string == "agents" }?["verified"]?.int == 0)          // divergiu: "nao verificado", nunca "ruim"
    #expect(rows.first { $0["name"]?.string == "y" && $0["tool"]?.string == "agents" }?["health"]?.string == "ok")
    #expect(try await db.exposures(of: "x").contains { $0["mode"]?.string == "copy" && $0["content_hash"]?.string == xHash && $0["scanned_at"] != .null })
    // origem herdada: copia pura fora do deposito quando o deposito perdeu a skill
    let db2 = try Database(path: ":memory:")
    try await db2.ingest(SkillScanner.scan([Root(tool: "claude", url: claude)]), origins: ["x": "o/x"])
    #expect(try await db2.skills().first { $0["name"]?.string == "x" }?["origin_inherited"]?.int == 1)
    // tema por (pasta, tipo): plugin homonimo nao herda o tema da skill pura
    let plug = dir.appendingPathComponent("plug/skills"); try skillDir(plug, "x")
    let db3 = try Database(path: ":memory:")
    try await db3.setTheme("x", kind: .pure, "dracula")
    try await db3.ingest(SkillScanner.scan([Root(tool: "agents", url: depot), Root(tool: "claude-plugin", url: plug, kind: .plugin)]), origins: [:])
    let t = try await db3.skills()
    #expect(t.first { $0["tool"]?.string == "agents" && $0["name"]?.string == "x" }?["theme"]?.string == "dracula")
    #expect(t.first { $0["tool"]?.string == "claude-plugin" }?["theme"] == .null)
}

/// Achado omp/Grok/Codex: root que e symlink para o deposito (~/.claude/skills) e ALIAS, nunca "copia".
@Test func symlinkedRootIsAliasNotCopyAndSystemRootAndContainerAreHandled() throws {
    let dir = tmp(), depot = dir.appendingPathComponent("agents/skills"), claude = dir.appendingPathComponent("claude/skills")
    try skillDir(depot, "x")
    try FileManager.default.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: claude, withDestinationURL: depot)         // ~/.claude/skills -> ~/.agents/skills
    let codex = dir.appendingPathComponent("codex/skills")
    try skillDir(codex.appendingPathComponent(".system"), "imagegen")                         // skill embutida da ferramenta
    // balde de plugins sincronizados dentro do deposito (caso real: ~/.agents/skills/synced)
    let bucket = depot.appendingPathComponent("synced"); try FileManager.default.createDirectory(at: bucket, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: bucket.appendingPathComponent(".bucket-abc").path, contents: Data())
    let r = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true), Root(tool: "claude-code", url: claude), Root(tool: "codex", url: codex)])
    #expect(r.exposures.first { $0.tool == "claude-code" && $0.skillDir == "x" }?.mode == "symlink")        // alias, nao copy
    #expect(!r.exposures.contains { $0.mode == "copy" })
    #expect(r.exposures.contains { $0.tool == "codex:system" && $0.skillDir == "imagegen" })                 // .system visivel como root proprio
    let synced = try #require(r.infos.first { $0.dirName == "synced" })
    #expect(synced.issues.map(\.code) == ["CONTAINER"] && Lint.health(synced.issues) == "warn")             // nao e "skill ruim"
}

@Test func harnessCatalogResolvesEnvXdgSharedPathsAndOnlyProposesCandidates() throws {
    #expect(Harnesses.all.count >= 70 && Harnesses.all.contains { $0.id == "claude-code" })
    let home = tmp(), fm = FileManager.default
    let codexCustom = home.appendingPathComponent("meu-codex")
    let spec = try #require(Harnesses.supplement.first { $0.id == "codex-home" })
    #expect(Harnesses.globalDir(spec, home: home, env: ["CODEX_HOME": codexCustom.path])?.path == codexCustom.appendingPathComponent("skills").path)
    #expect(Harnesses.globalDir(spec, home: home, env: [:])?.path == home.appendingPathComponent(".codex/skills").path)
    let amp = try #require(Harnesses.all.first { $0.id == "amp" })
    #expect(Harnesses.globalDir(amp, home: home, env: ["XDG_CONFIG_HOME": "/x/cfg"])?.path == "/x/cfg/agents/skills")
    // dois harnesses apontando para o MESMO diretorio geram DUAS raizes (cada relacao ferramenta x caminho existe)
    try fm.createDirectory(at: home.appendingPathComponent(".agents/skills"), withIntermediateDirectories: true)
    let shared = Harnesses.roots(home: home, env: [:]).filter { $0.url.path == home.appendingPathComponent(".agents/skills").path }
    #expect(shared.count >= 3)
    // candidato fora do catalogo: so proposto, nunca vira root sozinho
    try fm.createDirectory(at: home.appendingPathComponent(".ferramenta-nova/skills"), withIntermediateDirectories: true)
    let known = Harnesses.roots(home: home, env: [:])
    #expect(Harnesses.candidates(home: home, known: known, env: [:]).map { $0.path } == [home.appendingPathComponent(".ferramenta-nova/skills").path])
    #expect(!StandardRoots.all(home: home, lock: LockFile(url: home.appendingPathComponent("l.json"), skillsDir: home.appendingPathComponent(".agents/skills")), env: [:])
        .contains { $0.url.path.contains(".ferramenta-nova") })
    // projeto: so com aprovacao explicita e so os diretorios do catalogo que existem
    let proj = tmp(); try fm.createDirectory(at: proj.appendingPathComponent(".claude/skills"), withIntermediateDirectories: true)
    #expect(Harnesses.projectRoots(proj).contains { $0.tool == "claude-code" && $0.scope == "project" && $0.projectRoot == proj.path })
}

@Test func approvedRootsPersistAndFeedStandardRoots() async throws {
    let home = tmp(), cand = home.appendingPathComponent(".nova/skills"), proj = tmp()
    try FileManager.default.createDirectory(at: cand, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: proj.appendingPathComponent(".claude/skills"), withIntermediateDirectories: true)
    let db = try Database(path: ":memory:")
    try await db.approveRoot(path: cand.path, kind: "candidate", tool: "nova")
    try await db.approveRoot(path: proj.path, kind: "project")
    let a = try await db.approvedRoots()
    let roots = StandardRoots.all(home: home, lock: LockFile(url: home.appendingPathComponent("l.json"), skillsDir: home.appendingPathComponent(".agents/skills")), env: [:], approved: a)
    #expect(roots.contains { $0.tool == "nova" && $0.url.path == cand.path } && roots.contains { $0.scope == "project" })
    try await db.revokeRoot(path: cand.path)
    #expect(try await db.approvedRoots().candidates.isEmpty)
}

@Test func shrinkApprovalIsBoundToApprovedCountAndDepotHasItsOwnGuard() async throws {
    let dir = tmp(), big = dir.appendingPathComponent("big"), plug = dir.appendingPathComponent("plug")
    for i in 0..<12 { try skillDir(big, "s\(i)") }
    for i in 0..<40 { try skillDir(plug, "p\(i)") }
    let all = SkillScanner.scan([Root(tool: "agents", url: big), Root(tool: "x", url: plug, kind: .plugin)])
    let db = try Database(path: ":memory:")
    try await db.ingest(all, origins: [:])                              // 12 do deposito + 40 de plugin
    // perde TODO o deposito mas mantem os 40 plugins (>50% do total NAO caiu): guard proprio do deposito
    let onlyPlugins = all.filter { $0.tool != "agents" }
    await #expect(throws: ScanRefused.empty) { try await db.ingest(onlyPlugins, origins: [:]) }
    // ...a nao ser que o usuario confirme (desinstalou a ultima de proposito): antes nao havia saida (caca de 15/10)
    let dbAccept = try Database(path: ":memory:")
    try await dbAccept.ingest(all, origins: [:])
    try await dbAccept.ingest(onlyPlugins, origins: [:], acceptEmpty: true)
    #expect(try await dbAccept.skillCount() == 40)
    // deposito 12 -> 4 (-67%) com total 52 -> 44 (-15%): recusado pelo guard do deposito, aprovacao presa ao numero
    let depot4 = all.filter { $0.tool == "agents" }.prefix(4) + all.filter { $0.tool != "agents" }
    await #expect(throws: ScanRefused.shrink(from: 12, to: 4)) { try await db.ingest(Array(depot4), origins: [:]) }
    await #expect(throws: ScanRefused.shrink(from: 12, to: 4)) { try await db.ingest(Array(depot4), origins: [:], shrinkApprovedTo: 9) } // outro numero: recusa
    try await db.ingest(Array(depot4), origins: [:], shrinkApprovedTo: 4)
    #expect(try await db.skillCount() == 44)
}

@Test func evidenceHashNeverMixesWithOtherSource() async throws {
    let db = try Database(path: ":memory:"), dir = tmp(), depot = dir.appendingPathComponent("skills")
    try skillDir(depot, "a")
    let infos = SkillScanner.scan([Root(tool: "agents", url: depot)])
    try await db.ingest(infos, origins: ["a": "o/a"], hashes: ["a": "H"], lock: LockFile.Snapshot(version: 3, entries: ["a": #"{"source":"o/a","skillFolderHash":"H"}"#]))
    // lock agora diz source=B sem hash: nao pode herdar o hash H de A (daria verified falso)
    try await db.ingest(infos, origins: ["a": "o/b"], lock: LockFile.Snapshot(version: 3, entries: ["a": #"{"source":"o/b"}"#]))
    let r = try await db.skills().first
    #expect(r?["origin"]?.string == "o/b" && r?["folder_hash"] == .null && r?["verified"]?.int == 0)
    // saiu do lock: transicao registrada
    try await db.ingest(infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: ["z": #"{"source":"o/z"}"#]))
    #expect(try await db.recoveries().contains { $0["kind"]?.string == "left-lock" && $0["skill"]?.string == "a" })
}

@Test func compatIsPerKindAndSeesUniversalHarnessesAndAliasNames() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("agents/skills")
    try skillDir(depot, "clawness")
    let universal = [Root(tool: "agents", url: depot, required: true), Root(tool: "claude-code", url: depot), Root(tool: "cursor", url: depot), Root(tool: "warp", url: depot)]
    let r = SkillScanner.inspect(universal)
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], exposures: r.exposures)
    try await db.setCompat("clawness", tools: ["claude-code"])
    // 'cursor' e 'warp' leem o mesmo diretorio: a skill "so Claude" esta visivel para eles
    #expect(try await db.incompatibleExposures().compactMap { $0["tool"]?.string }.sorted() == ["cursor", "warp"])
    // restricao da skill PURA nao vale para plugin homonimo
    try await db.setCompat("clawness", kind: .plugin, tools: ["codex"])
    #expect(try await db.incompatibleExposures().count == 2)
    // banco de versao futura e recusado, nao ignorado
    let path = tmp().appendingPathComponent("v.db").path
    do { _ = try Database(path: path) }
    var raw: OpaquePointer?; sqlite3_open(path, &raw); sqlite3_exec(raw, "PRAGMA user_version=999", nil, nil, nil); sqlite3_close(raw)
    #expect(throws: (any Error).self) { try Database(path: path) }
}

@Test func unreadablePluginSubfolderMakesTheScanAbortInsteadOfShrinkingTheCatalog() throws {
    let base = tmp(), good = base.appendingPathComponent("cache/m/good/skills"), bad = base.appendingPathComponent("cache/m/bad")
    try skillDir(good, "a")
    try FileManager.default.createDirectory(at: bad.appendingPathComponent("skills"), withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: bad.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bad.path) }
    let r = SkillScanner.inspect(SkillScanner.pluginRoots(under: base))
    #expect(!r.unreadable.isEmpty && r.infos.isEmpty)   // parcial nunca vira inventario
}

@Test func brokenOptionalRootLooseFilesDotDirsAndNewerLockVersion() throws {
    let dir = tmp(), fm = FileManager.default, ok = dir.appendingPathComponent("ok/skills")
    try skillDir(ok, "a"); try skillDir(ok, ".clawness")                      // dot-dir REAL e inventariado
    try Data("solto".utf8).write(to: ok.appendingPathComponent("README.md"))  // arquivo solto nao e skill
    fm.createFile(atPath: ok.appendingPathComponent(".bucket-xyz").path, contents: Data())
    let r = SkillScanner.inspect([Root(tool: "t", url: ok)])
    #expect(r.infos.map(\.dirName).sorted() == [".clawness", "a"])
    // root OPCIONAL que e symlink para destino sumido (disco desmontado): ilegivel, nao "harness nao instalado"
    let dead = dir.appendingPathComponent("dead")
    try fm.createSymbolicLink(at: dead, withDestinationURL: dir.appendingPathComponent("nao-existe"))
    #expect(SkillScanner.inspect([Root(tool: "t", url: ok), Root(tool: "codex", url: dead)]).unreadable.map(\.tool) == ["codex"])
    // lock v4 com entradas que este app nao entende e newerVersion (nao "corrompido")
    #expect(LockFile.inspect(Data(#"{"version":4,"skills":{"a":"formato novo"}}"#.utf8)).integrity == .newerVersion(4))
    #expect(LockFile.isValidLock(Data(#"{"version":3,"skills":{"a":{"source":"o/a"}}}"#.utf8)))
    #expect(!LockFile.isValidLock(Data(#"{"version":3,"skills":{"a":{"sou"#.utf8)))     // lock torn (escrita pela metade)
}

@Test func backupRejectsTornLockBytes() throws {
    let dir = tmp(), lock = dir.appendingPathComponent("l.json")
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a"}}}"#.utf8).write(to: lock)
    let b = Backup(root: dir.appendingPathComponent("bk"))
    #expect(try b.dailyIfDue([lock], validate: LockFile.isValidLock) != nil)
    try Data(#"{"version":3,"skills":{"a":{"sou"#.utf8).write(to: lock)               // npx skills escrevendo no meio
    #expect(throws: Backup.BackupError.self) { try b.snapshot([lock], reason: "t", validate: LockFile.isValidLock) }
    #expect(try b.list().count == 1)                                                  // o snapshot corrompido NAO foi publicado
}

private func fakeExe(_ dir: URL, _ name: String, _ body: String) throws -> URL {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let u = dir.appendingPathComponent(name)
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: u)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
    return u
}

@Test func launcherDiscoveryValidatesEveryInstallAndNeverDownloadsByItself() throws {
    let home = tmp(), brew = home.appendingPathComponent("brew"), bun = home.appendingPathComponent(".bun/bin"), proj = tmp()
    _ = try fakeExe(brew, "skills", "echo 1.7.2"); _ = try fakeExe(brew, "npx", "true"); _ = try fakeExe(brew, "socket", "true")
    _ = try fakeExe(bun, "skills", "echo 1.5.0"); _ = try fakeExe(bun, "bunx", "true")
    // binario do PROJETO e codigo de terceiros: se for executado na descoberta, deixa este marcador
    let marker = proj.appendingPathComponent("EXECUTADO")
    _ = try fakeExe(proj.appendingPathComponent("node_modules/.bin"), "skills", "touch '\(marker.path)'; echo 9.9.9")
    try FileManager.default.createDirectory(at: proj.appendingPathComponent("node_modules/skills"), withIntermediateDirectories: true)
    try Data(#"{"name":"skills","version":"1.8.0"}"#.utf8).write(to: proj.appendingPathComponent("node_modules/skills/package.json"))
    let found = SkillsCLI.discover(env: ["PATH": brew.path + ":.:relativo"], home: home, projectDir: proj, includeSystemDirs: false, probe: { SkillsCLI.probeVersion($0) })
    #expect(!FileManager.default.fileExists(atPath: marker.path))                              // NUNCA executado na descoberta
    #expect(found.first?.kind == .projectLocal && found.first?.version == "1.8.0")            // versao vem do package.json
    #expect(SkillsCLI.choose(found)?.kind == .installed)                                       // projeto so com confianca explicita
    #expect(SkillsCLI.choose(found, trustProjectLocal: true)?.kind == .projectLocal)
    #expect(SkillsCLI.searchDirs(env: ["PATH": ".:rel:/abs"], home: home, includeSystem: false).filter { $0.path.hasSuffix("/abs") }.count == 1
        && !SkillsCLI.searchDirs(env: ["PATH": ".:rel"], home: home, includeSystem: false).contains { $0.lastPathComponent == "rel" })  // PATH relativo ignorado
    // caca de 15/10: node_modules/.bin de projeto no PATH nunca vira lancador "instalado"
    #expect(SkillsCLI.searchDirs(env: ["PATH": "/repo/node_modules/.bin:/abs"], home: home, includeSystem: false).map(\.path) .filter { $0.contains("node_modules") }.isEmpty)
    #expect(found.filter { $0.kind == .installed }.compactMap(\.version).sorted() == ["1.5.0", "1.7.2"])
    #expect(SkillsCLI.versionSkew(found).keys.sorted() == ["1.5.0", "1.7.2", "1.8.0"])         // versoes divergentes sao reportadas
    let npx = try #require(found.first { $0.kind == .runnerNpx })
    #expect(npx.argv.first?.hasSuffix("/socket") == true && npx.argv.dropFirst().first?.hasSuffix("/npx") == true && npx.argv.last == "skills")  // runner passa pelo filtro `socket`
    #expect(found.contains { $0.kind == .runnerBunx } && found.filter(\.downloadsCode).allSatisfy { $0.version == nil })
    let onlyRunners = found.filter(\.downloadsCode)
    #expect(SkillsCLI.choose(onlyRunners) == nil)                                              // sem binario validado: NAO baixa sozinho
    #expect(SkillsCLI.choose(onlyRunners, allowDownloading: true)?.kind == .runnerNpx)         // so com confirmacao do usuario
}

@Test func skillsCommandsRejectOptionInjection() throws {
    #expect(try SkillsCommands.update(names: ["a-b", "o/r"]).argv == ["update", "-g", "-y", "a-b", "o/r"])
    #expect(try SkillsCommands.add(source: "vercel-labs/agent-skills").argv == ["add", "vercel-labs/agent-skills", "-g", "-y", "--json"])
    #expect(throws: SkillsCommands.Invalid.self) { try SkillsCommands.remove(names: ["--all"]) }        // nome nunca vira opcao
    #expect(throws: SkillsCommands.Invalid.self) { try SkillsCommands.add(source: "x; rm -rf /") }
    #expect(throws: SkillsCommands.Invalid.self) { try SkillsCommands.update(names: ["a b"]) }
}

@Test func guardedRunBacksUpValidatesAndFlagsSuspectLockAfterTheCLI() async throws {
    let dir = tmp(), lockURL = dir.appendingPathComponent("l.json"), bk = Backup(root: dir.appendingPathComponent("bk"))
    let good = #"{"version":3,"skills":{"a":{"source":"o/a"},"b":{"source":"o/b"},"c":{"source":"o/c"},"d":{"source":"o/d"}}}"#
    try Data(good.utf8).write(to: lockURL)
    let lf = LockFile(url: lockURL, skillsDir: dir.appendingPathComponent("s"))
    let bin = dir.appendingPathComponent("bin")
    let harmless = try fakeExe(bin, "ok", "echo atualizado")
    let wiper = try fakeExe(bin, "wipe", "echo '{\"version\":3,\"skills\":{}}' > '\(lockURL.path)'")   // o incidente: CLI zera o lock
    func l(_ e: URL) -> SkillsLauncher { SkillsLauncher(kind: .installed, argv: [e.path], origin: "teste", version: "1.0.0") }
    let ok = try await GuardedRun.run(try SkillsCommands.update(), launcher: l(harmless), lock: lf, backup: bk)
    #expect(!ok.suspect && ok.output.stdout.contains("atualizado") && ok.before == 4)
    let bad = try await GuardedRun.run(try SkillsCommands.update(), launcher: l(wiper), lock: lf, backup: bk)
    #expect(bad.suspect && bad.restored)                                                       // lock zerado pelo CLI: suspeito E devolvido na hora
    #expect(lf.inspect().integrity == .ok(count: 4) && bad.after.integrity == .ok(count: 4))   // o backup VALIDADO de antes voltou
    let saved = try #require(bad.backup)
    let inSnap = try #require(try FileManager.default.subpathsOfDirectory(atPath: saved.path).first { $0.hasSuffix("l.json") })
    #expect(LockFile.isValidLock(try Data(contentsOf: saved.appendingPathComponent(inSnap))))
    // remocao pedida de 1 nome: perder UMA entrada e esperado; perder as outras e suspeito (e o CLI aqui apaga tudo)
    let removeOne = try SkillsCommands.remove(names: ["a"])
    #expect(removeOne.expectedRemovals == 1)
    let r1 = try await GuardedRun.run(removeOne, launcher: l(wiper), lock: lf, backup: bk, autoRestore: false)
    #expect(r1.suspect && !r1.restored && r1.after.integrity == .ok(count: 0))                 // sem autoRestore so reporta; zerar != remover 1
    // lock ja ruim (zerado) com baseline do app: nao roda (nao piorar)
    await #expect(throws: GuardedRun.Refused.self) { try await GuardedRun.run(try SkillsCommands.update(), launcher: l(harmless), lock: lf, backup: bk, baseline: 4) }
    try Data(good.utf8).write(to: lockURL)
    // projeto local so com confianca explicita; executavel que nao e confiavel nem chega a rodar
    let proj = SkillsLauncher(kind: .projectLocal, argv: [harmless.path], origin: "projeto", version: "1.0.0", trusted: false)
    await #expect(throws: GuardedRun.Refused.launcherNeedsConfirmation(harmless.path)) { try await GuardedRun.run(try SkillsCommands.update(), launcher: proj, lock: lf, backup: bk) }
    let runner = SkillsLauncher(kind: .runnerNpx, argv: [harmless.path], origin: "npx")
    await #expect(throws: GuardedRun.Refused.launcherNeedsConfirmation(harmless.path)) { try await GuardedRun.run(try SkillsCommands.update(), launcher: runner, lock: lf, backup: bk) }
}

@Test func strictYamlProblemsMakeTheSkillInvisibleToTheCLI() {
    let bad = Frontmatter.parse("---\nname: x\ndescription: Acesso a VM \"Win\" no VMware: usa o vmrun\n---\n")
    #expect(bad.problems.count == 1)                                                           // o `skills` PULA esta skill
    #expect(Frontmatter.parse("---\nname: x\ndescription: \"com: dois pontos\"\n---\n").problems.isEmpty)
    #expect(Frontmatter.parse("---\nname: x\ndescription: >\n  com: dois pontos\n---\n").problems.isEmpty)
    #expect(Frontmatter.parse("---\nname: x\ndescription: @invalido\n---\n").problems.count == 1)
}

@Test func linkOpsRepairRemoveExposeAreSymlinkOnlyReversibleAndRevalidated() throws {
    let dir = tmp(), fm = FileManager.default, depot = dir.appendingPathComponent("agents/skills"), tool = dir.appendingPathComponent("t/skills")
    try skillDir(depot, "a"); try skillDir(depot, "b"); try skillDir(tool, "real")                       // "real" = pasta real do usuario
    try fm.createSymbolicLink(at: tool.appendingPathComponent("a"), withDestinationURL: URL(fileURLWithPath: "../../gone/a"))      // quebrado, existe no deposito
    try fm.createSymbolicLink(at: tool.appendingPathComponent("ghost"), withDestinationURL: URL(fileURLWithPath: "../../gone/ghost")) // quebrado, nao existe
    let roots = [Root(tool: "agents", url: depot, required: true), Root(tool: "t", url: tool)]
    let ex = SkillScanner.inspect(roots).exposures
    let allowed = [Root(tool: "t", url: tool)]
    // conserta: so o que tem destino no deposito; "ghost" fica recusado (remover e decisao do usuario)
    var plan = LinkOps.planRepairBroken(ex, depot: depot, allowed: allowed)
    #expect(plan.steps.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["a"] && plan.refused.map(\.why) == [.targetMissing])
    #expect(plan.steps[0].target == "../../agents/skills/a")                                              // relativo, como o CLI cria
    let r = LinkOps.apply(plan, allowed: allowed, depot: depot)
    #expect(r.applied.count == 1 && fm.fileExists(atPath: tool.appendingPathComponent("a").path))          // agora resolve
    // desfazer devolve o link quebrado original
    _ = LinkOps.undo(r.applied, allowed: allowed, depot: depot)
    #expect(try fm.destinationOfSymbolicLink(atPath: tool.appendingPathComponent("a").path).hasSuffix("gone/a"))      // voltou ao quebrado original
    // remover: pasta real NUNCA; link sim
    let all = SkillScanner.inspect(roots).exposures.filter { $0.tool == "t" }
    plan = LinkOps.planRemove(all, depot: depot, allowed: allowed)
    #expect(plan.refused.contains { $0.path.hasSuffix("/real") && $0.why == .notASymlink } && plan.steps.count == 2)
    _ = LinkOps.apply(plan, allowed: allowed, depot: depot)
    #expect(fm.fileExists(atPath: tool.appendingPathComponent("real/SKILL.md").path))                       // dado do usuario intacto
    #expect((try? fm.destinationOfSymbolicLink(atPath: tool.appendingPathComponent("ghost").path)) == nil)
    // ferramenta que le o deposito direto: nao ha link dela para remover
    let universal = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true), Root(tool: "cursor", url: depot)]).exposures.filter { $0.tool == "cursor" }
    #expect(LinkOps.planRemove(universal, depot: depot, allowed: [Root(tool: "cursor", url: depot)]).refused.allSatisfy { $0.why == .readsDepotDirectly })
    // expor: cria em raiz normal; recusa raiz que e alias do deposito, destino ausente e caminho ocupado
    let t2 = dir.appendingPathComponent("t2/skills"); try fm.createDirectory(at: t2, withIntermediateDirectories: true)
    let alias = dir.appendingPathComponent("claude/skills"); try fm.createDirectory(at: alias.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: alias, withDestinationURL: depot)
    let ep = LinkOps.planExpose(skillDir: "b", depot: depot, roots: [Root(tool: "t2", url: t2), Root(tool: "claude-code", url: alias), Root(tool: "t", url: tool)])
    #expect(Set(ep.steps.map(\.path)) == [t2.appendingPathComponent("b").path, tool.appendingPathComponent("b").path] && ep.refused.map(\.why) == [.rootIsAlias])
    #expect(LinkOps.planExpose(skillDir: "nada", depot: depot, roots: [Root(tool: "t2", url: t2)]).refused.map(\.why) == [.targetMissing])
    #expect(LinkOps.apply(ep, allowed: [Root(tool: "t2", url: t2)], depot: depot).applied.count == 1)
    #expect(LinkOps.planExpose(skillDir: "b", depot: depot, roots: [Root(tool: "t2", url: t2)]).refused.map(\.why) == [.exists])
    // o disco mudou entre planejar e aplicar: recusa; e fora das raizes permitidas: recusa
    try fm.removeItem(at: t2.appendingPathComponent("b")); try fm.createSymbolicLink(at: t2.appendingPathComponent("b"), withDestinationURL: URL(fileURLWithPath: "outro"))
    let stale = LinkPlan(steps: [LinkStep(kind: .remove, path: t2.appendingPathComponent("b").path, target: nil, expectedOld: "../../agents/skills/b")])
    #expect(LinkOps.apply(stale, allowed: [Root(tool: "t2", url: t2)], depot: depot).refused.map(\.why) == [.changedSincePlan])
    #expect(LinkOps.apply(stale, allowed: [Root(tool: "x", url: tool)], depot: depot).refused.map(\.why) == [.outsideAllowedRoots])
}

@Test func restoreFindsVerifiedCopyAndCopiesWithoutEverOverwriting() async throws {
    let dir = tmp(), fm = FileManager.default, depot = dir.appendingPathComponent("agents/skills"), other = dir.appendingPathComponent("kilo/skills")
    try skillDir(depot, "y"); try skillDir(other, "x"); try skillDir(other, "z")
    try Data("conteudo extra".utf8).write(to: other.appendingPathComponent("x/ref.md"))
    let xHash = try #require(try GitTree.sha(of: other.appendingPathComponent("x")))
    let roots = [Root(tool: "agents", url: depot, required: true), Root(tool: "kilo", url: other)]
    let r = SkillScanner.inspect(roots)
    let db = try Database(path: ":memory:")
    // lock conhece x (com o hash certo) e z (com um hash que a copia NAO reproduz); o deposito so tem y
    let snap = LockFile.Snapshot(version: 3, entries: ["x": #"{"source":"o/x","skillFolderHash":"\#(xHash)"}"#, "z": #"{"source":"o/z","skillFolderHash":"outro"}"#, "y": #"{"source":"o/y"}"#])
    try await db.ingest(r.infos, origins: ["x": "o/x", "z": "o/z", "y": "o/y"], hashes: ["x": xHash, "z": "outro"], lock: snap, exposures: r.exposures)
    let cands = try await db.restoreCandidates()
    #expect(cands.keys.sorted() == ["x", "z"])                                                           // y esta no deposito: nada a restaurar
    let cx = try #require(cands["x"]?.first), cz = try #require(cands["z"]?.first)
    #expect(cx.verified && !cz.verified)
    // nao verificada exige confirmacao; verificada copia, confere o hash DEPOIS de copiar e nunca sobrescreve
    #expect(throws: Restore.Refused.unverifiedNeedsConfirmation) { try Restore.apply(cz, depot: depot) }
    let dest = try Restore.apply(cx, depot: depot)
    #expect(try GitTree.sha(of: dest) == xHash && fm.fileExists(atPath: dest.appendingPathComponent("ref.md").path))
    #expect(throws: Restore.Refused.exists(depot.appendingPathComponent("x").path)) { try Restore.apply(cx, depot: depot) }
    #expect(try fm.contentsOfDirectory(atPath: depot.path).filter { $0.hasPrefix(".restore-") }.isEmpty)    // staging limpo
    _ = try Restore.apply(cz, depot: depot, allowUnverified: true)                                        // com confirmacao explicita
    // nome e um caminho: nunca sai do deposito
    let evil = RestoreCandidate(name: "../evil", source: other.path, tool: "kilo", verified: true, expectedHash: nil, localHash: nil)
    #expect(throws: Restore.Refused.badName("../evil")) { try Restore.apply(evil, depot: depot) }
    // copia corrompida em transito (hash esperado diferente): staging descartado, nada publicado
    let wrong = RestoreCandidate(name: "w", source: other.appendingPathComponent("x").path, tool: "kilo", verified: true, expectedHash: "0000", localHash: "0000")
    #expect(throws: (any Error).self) { try Restore.apply(wrong, depot: depot) }
    #expect(!fm.fileExists(atPath: depot.appendingPathComponent("w").path))
}

/// Achados omp/Muse/Codex da rodada 3: o runner nunca pendura, o ambiente do filho e allowlist, binario inseguro nao roda.
@Test func processRunnerKillsStubbornChildAndDropsDangerousEnv() async throws {
    let dir = tmp(), bin = dir.appendingPathComponent("bin")
    let stubborn = try fakeExe(bin, "teimoso", "trap '' TERM; echo comecou; while true; do sleep 1; done")      // ignora SIGTERM
    let t0 = Date()
    let r = try await ProcessRunner.run([stubborn.path], env: ["PATH": "/usr/bin:/bin"], timeout: 0.5, killGrace: 0.5)
    #expect(r.timedOut && Date().timeIntervalSince(t0) < 8 && r.stdout.contains("comecou"))                       // SIGKILL; nao pendura
    let envDump = try fakeExe(bin, "env", "echo \"NODE=$NODE_OPTIONS|HOME=$HOME|CI=$CI\"; case \"$PATH\" in /*) echo pathok;; esac")
    let childEnv = SkillsCLI.childEnvironment(from: ["NODE_OPTIONS": "--require /tmp/evil", "NODE_PATH": "/tmp", "HOME": "/Users/x", "SECRET": "s"], home: dir)
    #expect(childEnv["NODE_OPTIONS"] == nil && childEnv["NODE_PATH"] == nil && childEnv["SECRET"] == nil && childEnv["HOME"] == "/Users/x" && childEnv["CI"] == "1")
    #expect(childEnv["PATH"]?.contains("/usr/bin") == true && childEnv["PATH"]?.split(separator: ":").allSatisfy { $0.hasPrefix("/") } == true)
    // proxy (pode ter usuario:senha), agente SSH e certificados NUNCA vao para o filho, nem para binario confiavel (decisao do usuario)
    let net = ["HTTPS_PROXY": "http://u:p@px", "SSH_AUTH_SOCK": "/s", "NODE_EXTRA_CA_CERTS": "/ca.pem"]
    for fwd in [false, true] { #expect(Set(net.keys).isDisjoint(with: SkillsCLI.childEnvironment(from: net, home: dir, forwardTokens: fwd).keys)) }
    let out = try await ProcessRunner.run([envDump.path], env: childEnv, timeout: 10)
    #expect(out.stdout.contains("NODE=|") && out.stdout.contains("pathok") && !out.timedOut)
    // saida gigante e truncada no limite, sem estourar memoria
    let flood = try fakeExe(bin, "flood", "yes xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx | head -c 3000000")
    let f = try await ProcessRunner.run([flood.path], env: ["PATH": "/usr/bin:/bin"], timeout: 20, maxBytes: 1000)
    #expect(f.stdout.utf8.count <= 1000)
}

/// Revisao 11 (P-17): o SIGTERM do `terminate()` ja vai ao grupo, mas um filho que ignora/trata TERM (npm instala tratador)
/// sobrevivia: o lancador morria, `isRunning` ficava falso e o SIGKILL nunca saia. Agora o SIGKILL vai ao GRUPO.
@Test func processRunnerTimeoutKillsWholeProcessGroup() async throws {
    let dir = tmp(), bin = dir.appendingPathComponent("bin"), marker = dir.appendingPathComponent("neto-gravou")
    let launcher = try fakeExe(bin, "lancador", "(trap '' TERM; sleep 2; touch '\(marker.path)') & wait")
    let r = try await ProcessRunner.run([launcher.path], env: ["PATH": "/usr/bin:/bin"], timeout: 0.3, killGrace: 0.3)
    #expect(r.timedOut)
    try await Task.sleep(for: .seconds(3))
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    // e o resultado so volta depois do SIGKILL ao grupo: o neto ja nao existe quando quem chamou confere o lock
    let pidFile = dir.appendingPathComponent("neto.pid")
    let l2 = try fakeExe(bin, "lancador2", "(trap '' TERM; sleep 30) & echo $! > '\(pidFile.path)'; wait")
    _ = try await ProcessRunner.run([l2.path], env: ["PATH": "/usr/bin:/bin"], timeout: 0.3, killGrace: 0.3)
    let neto = Int32(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    #expect(neto > 0 && kill(neto, 0) != 0)
}

@Test func untrustedLauncherIsNeverExecutedNorChosen() async throws {
    let dir = tmp(), bin = dir.appendingPathComponent("bin"), marker = dir.appendingPathComponent("rodou")
    let evil = try fakeExe(bin, "skills", "touch '\(marker.path)'; echo 1.0.0")
    try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: evil.path)               // gravavel por outros
    let found = SkillsCLI.discover(env: ["PATH": bin.path], home: dir, includeSystemDirs: false, probe: { SkillsCLI.probeVersion($0) })
    let l = try #require(found.first { $0.kind == .installed })
    #expect(!l.trusted && l.version == nil && !FileManager.default.fileExists(atPath: marker.path) && SkillsCLI.choose(found) == nil)  // nem `--version` roda
    let lockURL = dir.appendingPathComponent("l.json"); try Data(#"{"version":3,"skills":{"a":{"source":"o/a"}}}"#.utf8).write(to: lockURL)
    await #expect(throws: GuardedRun.Refused.launcherNotTrusted(evil.path)) {
        try await GuardedRun.run(try SkillsCommands.update(), launcher: l, lock: LockFile(url: lockURL, skillsDir: dir), backup: Backup(root: dir.appendingPathComponent("bk")))
    }
    #expect(throws: SkillsCommands.Invalid.self) { try SkillsCommands.add(source: "a/../../etc") }
    #expect(throws: SkillsCommands.Invalid.self) { try SkillsCommands.remove(names: []) }                      // erro tipado, nao crash
}

@Test func linkOpsNeverDeleteARealFolderThatReplacedTheLinkAndRestoreStaysInsideDepot() throws {
    let dir = tmp(), fm = FileManager.default, depot = dir.appendingPathComponent("agents/skills"), tool = dir.appendingPathComponent("t/skills")
    try skillDir(depot, "a"); try fm.createDirectory(at: tool, withIntermediateDirectories: true)
    let path = tool.appendingPathComponent("a")
    try fm.createSymbolicLink(at: path, withDestinationURL: depot.appendingPathComponent("a"))
    let dest = try fm.destinationOfSymbolicLink(atPath: path.path)
    let plan = LinkPlan(steps: [LinkStep(kind: .remove, path: path.path, target: nil, expectedOld: dest),
                                LinkStep(kind: .replace, path: path.path, target: "x", expectedOld: dest)])
    // na janela entre planejar e aplicar, o usuario troca o LINK por uma PASTA REAL com dados
    try fm.removeItem(at: path); try fm.createDirectory(at: path, withIntermediateDirectories: true)
    try Data("meus dados".utf8).write(to: path.appendingPathComponent("importante.txt"))
    let r = LinkOps.apply(plan, allowed: [Root(tool: "t", url: tool)], depot: depot)
    #expect(r.applied.isEmpty && r.refused.count == 2)
    #expect(fm.fileExists(atPath: path.appendingPathComponent("importante.txt").path))                          // nada foi apagado
    // replace valido e atomico: nao deixa temporarios nem janela sem link
    try fm.removeItem(at: path); try fm.createSymbolicLink(at: path, withDestinationURL: URL(fileURLWithPath: "/tmp/antigo"))
    let old = try fm.destinationOfSymbolicLink(atPath: path.path)
    let ok = LinkOps.apply(LinkPlan(steps: [LinkStep(kind: .replace, path: path.path, target: "../../agents/skills/a", expectedOld: old)]), allowed: [Root(tool: "t", url: tool)], depot: depot)
    #expect(ok.applied.count == 1 && fm.fileExists(atPath: path.appendingPathComponent("SKILL.md").path))
    #expect(try fm.contentsOfDirectory(atPath: tool.path).filter { $0.contains(".sm-") }.isEmpty)
    #expect(LinkOps.planExpose(skillDir: "../fora", depot: depot, roots: [Root(tool: "t", url: tool)]).steps.isEmpty)   // nome nao escapa da raiz
    // restore: origem dentro do deposito ou alias dele e recusada; nome com ponto inicial tambem
    let inside = RestoreCandidate(name: "b", source: depot.appendingPathComponent("a").path, tool: "x", verified: true, expectedHash: "0000", localHash: "0000")
    #expect(throws: Restore.Refused.sourceInsideDepot(inside.source)) { try Restore.apply(inside, depot: depot) }
    #expect(throws: Restore.Refused.badName(".restore-x")) { try Restore.apply(RestoreCandidate(name: ".restore-x", source: tool.path, tool: "x", verified: true, expectedHash: nil, localHash: nil), depot: depot) }
}

@Test func lockRestoreFromBackupJournalAndRestoreHistoryAreDurable() async throws {
    let dir = tmp(), lockURL = dir.appendingPathComponent("l.json"), bk = Backup(root: dir.appendingPathComponent("bk"))
    let good = #"{"version":3,"skills":{"a":{"source":"o/a"},"b":{"source":"o/b"}}}"#
    try Data(good.utf8).write(to: lockURL)
    let lf = LockFile(url: lockURL, skillsDir: dir)
    let snap = try bk.snapshot([lockURL], reason: "pre", validate: LockFile.isValidLock)
    try Data(#"{"version":3,"skills":{}}"#.utf8).write(to: lockURL)                 // o CLI zerou
    try lf.restore(from: snap, backup: bk)
    #expect(lf.inspect().integrity == .ok(count: 2))                                // voltou
    #expect(try bk.list().count >= 2)                                               // e restaurar tambem deixou backup do estado anterior
    // snapshot invalido nunca restaura
    let badSnap = dir.appendingPathComponent("bad"); try FileManager.default.createDirectory(at: badSnap, withIntermediateDirectories: true)
    try Data("{lixo".utf8).write(to: badSnap.appendingPathComponent("l.json"))
    #expect(throws: Backup.BackupError.self) { try lf.restore(from: badSnap, backup: bk) }
    // diario de links sobrevive ao app: grava, reabre como desfazivel, marca como desfeito
    let db = try Database(path: ":memory:")
    let steps = [LinkStep(kind: .create, path: "/x/t/a", target: "../a", expectedOld: nil), LinkStep(kind: .remove, path: "/x/t/b", target: nil, expectedOld: "../b")]
    try await db.recordLinkResult(steps)
    let pend = try await db.undoableLinkSteps()
    #expect(pend.map(\.step) == steps)
    try await db.markLinkSteps(pend.map(\.id), result: "undone")
    #expect(try await db.undoableLinkSteps().isEmpty)
    // restore pela porta do Database registra sucesso E recusa no historico
    let depot = dir.appendingPathComponent("agents/skills"), src = dir.appendingPathComponent("o/x")
    try skillDir(dir.appendingPathComponent("o"), "x"); try FileManager.default.createDirectory(at: depot, withIntermediateDirectories: true)
    let c = RestoreCandidate(name: "x", source: src.path, tool: "o", verified: false, expectedHash: nil, localHash: nil)
    await #expect(throws: Restore.Refused.unverifiedNeedsConfirmation) { try await db.restore(c, depot: depot) }
    _ = try await db.restore(c, depot: depot, allowUnverified: true)
    let results = try await db.recoveries().filter { $0["kind"]?.string == "restore" }.compactMap { $0["result"]?.string }
    #expect(results.sorted() == ["ok", "refused"])
}

@Test func yamlStrictExtrasAndSystemToolNamesDoNotCollide() async throws {
    #expect(Frontmatter.parse("---\nname: a\nname: b\n---\n").problems.contains { $0.contains("duplicada") })
    #expect(Frontmatter.parse("---\nname: a\ndescription: - foo\n---\n").problems.count == 1)
    #expect(Frontmatter.parse("---\nname: a\n\tdescription: x\n---\n").problems.contains { $0.contains("TAB") })
    let db = try Database(path: ":memory:"), dir = tmp(), r = dir.appendingPathComponent("foo-system/skills")
    try skillDir(r, "k")
    let ex = SkillScanner.inspect([Root(tool: "foo-system", url: r)])      // ferramenta REAL chamada "foo-system": nao e '<tool>-system' de "foo"
    try await db.ingest(ex.infos, origins: [:], exposures: ex.exposures)
    try await db.setCompat("k", tools: ["foo-system"])
    #expect(try await db.incompatibleExposures().isEmpty)
}

@Test func applyConfinesLinkTargetsToTheDepotAndRestoreRefusesSymlinksAndStagesOutsideDepot() throws {
    let dir = tmp(), fm = FileManager.default, depot = dir.appendingPathComponent("agents/skills"), tool = dir.appendingPathComponent("t/skills")
    try skillDir(depot, "a"); try fm.createDirectory(at: tool, withIntermediateDirectories: true); try skillDir(dir.appendingPathComponent("fora"), "x")
    let allowed = [Root(tool: "t", url: tool)]
    // plano vindo de fora com destino que NAO e pasta direta do deposito: recusado na aplicacao
    for target in ["../../fora/x", "/etc", "../../agents/skills/a/../../..", "../../agents/skills/inexistente"] {
        let r = LinkOps.apply(LinkPlan(steps: [LinkStep(kind: .create, path: tool.appendingPathComponent("l").path, target: target, expectedOld: nil)]), allowed: allowed, depot: depot)
        #expect(r.applied.isEmpty && r.refused.map(\.why) == [.targetMissing])
    }
    #expect(LinkOps.apply(LinkPlan(steps: [LinkStep(kind: .create, path: tool.appendingPathComponent("l").path, target: "../../agents/skills/a", expectedOld: nil)]), allowed: allowed, depot: depot).applied.count == 1)
    // restore: symlink interno recusado; nome fora do alfabeto do CLI recusado; staging nao fica no deposito
    let src = dir.appendingPathComponent("o/s"); try skillDir(dir.appendingPathComponent("o"), "s")
    try fm.createSymbolicLink(at: src.appendingPathComponent("evil"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
    let withLink = RestoreCandidate(name: "s", source: src.path, tool: "o", verified: false, expectedHash: nil, localHash: nil)
    do { _ = try Restore.apply(withLink, depot: depot, allowUnverified: true); Issue.record("deveria recusar symlink interno") }
    catch Restore.Refused.containsSymlink(let p) { #expect(p.hasSuffix("/s/evil")) }       // (caminho vem resolvido: /private/var)
    try fm.removeItem(at: src.appendingPathComponent("evil"))
    #expect(throws: Restore.Refused.badName("com espaco")) { try Restore.apply(RestoreCandidate(name: "com espaco", source: src.path, tool: "o", verified: false, expectedHash: nil, localHash: nil), depot: depot, allowUnverified: true) }
    // "verificada" sem hash esperado nao prova nada
    #expect(throws: Restore.Refused.unverifiedNeedsConfirmation) { try Restore.apply(RestoreCandidate(name: "s", source: src.path, tool: "o", verified: true, expectedHash: nil, localHash: nil), depot: depot) }
    let dest = try Restore.apply(withLink, depot: depot, allowUnverified: true)
    #expect(fm.fileExists(atPath: dest.appendingPathComponent("SKILL.md").path))
    #expect(try fm.contentsOfDirectory(atPath: depot.path).allSatisfy { !$0.hasPrefix(".") })                // nada de staging dentro do deposito
}

@Test func repairRefusesLocksTheAppDoesNotUnderstandAndDepotShrinkNeedsItsOwnApproval() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("skills"), lock = dir.appendingPathComponent("l.json")
    try FileManager.default.createDirectory(at: depot, withIntermediateDirectories: true)
    try Data(#"{"version":4,"skills":{"gone":{"source":"o/g"}}}"#.utf8).write(to: lock)
    #expect(throws: LockFile.LockError.notOk) { try LockFile(url: lock, skillsDir: depot).repairOrphans(approved: ["gone"], backup: Backup(root: dir.appendingPathComponent("bk"))) }
    // aprovar "total 52 -> 44" nao libera "deposito 12 -> 4"
    let big = dir.appendingPathComponent("big"), plug = dir.appendingPathComponent("plug")
    for i in 0..<12 { try skillDir(big, "s\(i)") }
    for i in 0..<40 { try skillDir(plug, "p\(i)") }
    let all = SkillScanner.scan([Root(tool: "agents", url: big), Root(tool: "x", url: plug, kind: .plugin)])
    let db = try Database(path: ":memory:")
    try await db.ingest(all, origins: [:])
    let smaller = Array(all.filter { $0.tool == "agents" }.prefix(4)) + all.filter { $0.tool != "agents" }
    await #expect(throws: ScanRefused.shrink(from: 12, to: 4)) { try await db.ingest(smaller, origins: [:], shrinkApprovedTo: smaller.count) }
    // compat valida contra o catalogo quando a UI pede
    await #expect(throws: CompatError.unknownTool("claude", suggestion: "claude-code")) { try await db.setCompat("x", tools: ["claude"], validateAgainstCatalog: true) }
    try await db.setCompat("x", tools: ["claude-code"], validateAgainstCatalog: true)
}

@Test func projectRootsKeepEveryToolAndYamlQuotesHaveNoFalsePositive() async throws {
    let proj = tmp(); try FileManager.default.createDirectory(at: proj.appendingPathComponent(".agents/skills"), withIntermediateDirectories: true)
    let n = Harnesses.projectRoots(proj).filter { $0.url.path.hasSuffix("/.agents/skills") }.count
    #expect(n >= 5)                                                                                // varias ferramentas universais, uma exposicao cada
    #expect(Frontmatter.parse("---\nname: a\ndescription: \"abre e nao fecha\n---\n").problems.contains { $0.contains("aspas") })
    #expect(Frontmatter.parse("---\nname: a\ndescription: \"'aspas internas' ok\"\n---\n").problems.isEmpty)       // sem falso positivo
    #expect(Frontmatter.parse("---\nname: a\ndescription: \"linha um\n  linha dois\"\n---\n").problems.isEmpty)     // fecha na continuacao
    // runSkills do Database registra no historico duravel (ok, suspeita/restauracao, recusa)
    let dir = tmp(), lockURL = dir.appendingPathComponent("l.json"), bk = Backup(root: dir.appendingPathComponent("bk")), db = try Database(path: ":memory:")
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a"},"b":{"source":"o/b"},"c":{"source":"o/c"},"d":{"source":"o/d"}}}"#.utf8).write(to: lockURL)
    let lf = LockFile(url: lockURL, skillsDir: dir)
    let wipe = try fakeExe(dir.appendingPathComponent("bin"), "wipe", "echo '{\"version\":3,\"skills\":{}}' > '\(lockURL.path)'")
    let l = SkillsLauncher(kind: .installed, argv: [wipe.path], origin: "t", version: "1.0.0")
    let rep = try await db.runSkills(try SkillsCommands.update(), launcher: l, lock: lf, backup: bk)
    #expect(rep.restored && lf.inspect().integrity == .ok(count: 4))
    let h = try await db.recoveries().filter { $0["kind"]?.string == "skills-cli" }
    #expect(h.first?["result"]?.string == "restored" && h.first?["backup"] != .null)
}

@Test func missingRequiredDepotAbortsScanInsteadOfPartialInventory() throws {
    let dir = tmp(), claude = dir.appendingPathComponent("claude/skills")
    try FileManager.default.createDirectory(at: claude.appendingPathComponent("x"), withIntermediateDirectories: true)
    let depotGone = Root(tool: "agents", url: dir.appendingPathComponent("agents/skills"), required: true)
    let r = SkillScanner.inspect([depotGone, Root(tool: "claude", url: claude)])
    #expect(r.unreadable.map(\.tool) == ["agents"] && r.infos.isEmpty && r.exposures.isEmpty)   // nada parcial escapa
    #expect(SkillScanner.inspect([Root(tool: "claude", url: claude), Root(tool: "absent", url: dir.appendingPathComponent("zz"))]).unreadable.isEmpty) // ausente opcional e normal
}

@Test func lockSkillsKeyMustBeObjectAndSafeEditKeepsMode() throws {
    let dir = tmp(), lock = dir.appendingPathComponent("l.json")
    try Data(#"{"version":3,"skills":[1,2]}"#.utf8).write(to: lock)
    #expect(throws: LockFile.LockError.malformedEntry("skills")) { try LockFile(url: lock, skillsDir: dir).entries() }
    #expect(LockFile(url: lock, skillsDir: dir).integrity() == .invalid)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lock.path)
    try Backup(root: dir.appendingPathComponent("bk")).safeEdit(lock) { _ in Data("{}".utf8) }
    #expect((try FileManager.default.attributesOfItem(atPath: lock.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

@Test func frontmatterHandlesCRLFAndBOM() {
    let r = Frontmatter.parse("\u{FEFF}---\r\nname: foo\r\ndescription: bar\r\n---\r\ncorpo")
    #expect(r.fields["name"] == "foo" && r.fields["description"] == "bar")
}

@Test func safeEditWritesThroughSymlinkAndBackupHasBytes() throws {
    let dir = tmp(), real = dir.appendingPathComponent("real.json"), link = dir.appendingPathComponent("link.json")
    try Data("old".utf8).write(to: real)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    try Backup(root: dir.appendingPathComponent("bk")).safeEdit(link) { _ in Data("new".utf8) }
    #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil) // link continua link
    #expect(try String(contentsOf: real, encoding: .utf8) == "new")
}

@Test func emptyScanNeverWipesInventoryAndThemesSurvive() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent("skills/x")
    try FileManager.default.createDirectory(at: depot, withIntermediateDirectories: true)
    try Data("---\nname: x\ndescription: d\n---\n".utf8).write(to: depot.appendingPathComponent("SKILL.md"))
    let db = try Database(path: ":memory:")
    try await db.ingest(SkillScanner.scan([Root(tool: "agents", url: depot.deletingLastPathComponent())]), origins: [:], themes: ["x": "dracula"])
    await #expect(throws: ScanRefused.empty) { try await db.ingest([], origins: [:]) } // deposito sumiu: recusa, tipada para a UI
    #expect(try await db.skills().count == 1)
    try await db.ingest(SkillScanner.scan([Root(tool: "agents", url: depot.deletingLastPathComponent())]), origins: [:])
    #expect(try await db.skills().first?["theme"]?.string == "dracula")                // tema por pasta sobrevive
    try await db.acceptLockBaseline(count: 7)
    #expect(try await db.setting("lock_count") == "7")                                  // caminho de aceite do guard shrunk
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
    let infos = SkillScanner.scan([Root(tool: "agents", url: depot), Root(tool: "claude-plugin", url: plugin.deletingLastPathComponent(), kind: .plugin)])
    let db = try Database(path: ":memory:")
    let snap = try lf.snapshot()
    let e = try lf.entries()
    try await db.ingest(infos, origins: e.compactMapValues { $0["source"] as? String }, hashes: e.compactMapValues { $0["skillFolderHash"] as? String }, lock: snap)
    var rows = try await db.skills()
    #expect(rows.first { $0["tool"]?.string == "claude-plugin" }?["origin"] == .null) // homonimo de plugin NAO herda origem
    #expect(rows.first { $0["tool"]?.string == "agents" && $0["name"]?.string == "a" }?["origin"]?.string == "o/a")
    #expect(try await db.setting("lock_count") == "2")                                  // atomico com o ingest

    try await db.setTheme("b", "gruvbox")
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
    #expect(try await db.knownProvenance().origins["b"] == nil)                          // saiu do lock: nao contamina recriacao futura
    #expect(try await db.knownProvenance(includeLost: true).origins["b"] == "o/b")       // mas segue como candidato de restauracao

    try await db.recordRecovery(kind: "restore", skill: "b", source: "/x", dest: "/y", result: "ok")
    try await db.log("info", "ciclico", cap: 1); try await db.log("info", "ciclico2", cap: 1)
    let all = try await db.recoveries()
    #expect(all.filter { $0["kind"]?.string == "restore" }.count == 1)                  // historico duravel, independente do log ciclico
    // "a" perdeu o hash/ref ao reaparecer no lock: evidencia boa mantida e a mudanca ficou registrada (antes/depois)
    let ev = all.first { $0["kind"]?.string == "evidence-change" && $0["skill"]?.string == "a" }
    #expect(ev?["result"]?.string == "kept-previous" && ev?["before_state"]?.string?.contains("h1") == true)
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
    try await db.ingest(SkillScanner.scan(roots), origins: [:], exposures: SkillScanner.exposures(roots))
    try await db.setCompat("clawness", tools: ["claude"])
    let bad = try await db.incompatibleExposures()
    #expect(bad.map { $0["tool"]?.string } == ["codex"])                                  // clawness no codex = indevido
    #expect(bad.first?["mode"]?.string == "symlink")
    // As duas regras (por caminho no banco; por item na UI) tem de concordar sobre QUEM esta fora
    let item = try #require(try await db.catalog().first { $0.dir == "clawness" })
    #expect(item.misplacedTools == bad.compactMap { $0["tool"]?.string })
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
    let r = SkillScanner.unreadable([Root(tool: "a", url: locked), Root(tool: "b", url: dir.appendingPathComponent("absent"))])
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
    let roots = [Root(tool: "agents", url: store), Root(tool: "claude", url: alias)] + SkillScanner.pluginRoots(under: dir.appendingPathComponent("plugins"))
    let infos = SkillScanner.scan(roots)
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
    let infos = SkillScanner.scan([Root(tool: "agents", url: root)])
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

/// Revisao pi (altas): `probeVersion` nao pendura com neto segurando o pipe; copia RENOMEADA e candidata pelo hash do lock.
@Test func probeVersionSurvivesGrandchildHoldingPipeAndRenamedCopyIsACandidate() async throws {
    let dir = tmp(), bin = dir.appendingPathComponent("bin")
    // o neto herda o stdout e dorme: o antigo readDataToEndOfFile esperava esse EOF para sempre
    let holder = try fakeExe(bin, "skills", "echo 2.3.4; (sleep 30) &")
    let t0 = Date()
    #expect(SkillsCLI.probeVersion(holder, timeout: 5) == "2.3.4" && Date().timeIntervalSince(t0) < 8)

    let depot = dir.appendingPathComponent("agents/skills"), other = dir.appendingPathComponent("codex/skills")
    try skillDir(depot, "y"); try skillDir(other, "bar")                       // "bar" e, na verdade, a skill perdida "foo"
    let h = try #require(try GitTree.sha(of: other.appendingPathComponent("bar")))
    let r = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true), Root(tool: "codex", url: other)])
    let db = try Database(path: ":memory:")
    let snap = LockFile.Snapshot(version: 3, entries: ["foo": #"{"source":"o/foo","skillFolderHash":"\#(h)"}"#, "y": #"{"source":"o/y"}"#])
    try await db.ingest(r.infos, origins: ["foo": "o/foo", "y": "o/y"], hashes: ["foo": h], lock: snap, exposures: r.exposures)
    let c = try #require(try await db.restoreCandidates()["foo"]?.first)
    #expect(c.verified && c.name == "foo" && c.source.hasSuffix("codex/skills/bar"))
    #expect(try GitTree.sha(of: Restore.apply(c, depot: depot)) == h)          // restaura sob o nome do lock
}

/// Teste em Linux real (17/10, scripts/linux-home): `skills add -a claude-code` grava a pasta REAL em ~/.claude/skills, sem deposito
/// (destino unico -> copy). Nao e orfa nem perdida: nunca entra em lote. Com atalho quebrado para o nome (prova de que vivia no
/// deposito), continua perdida e restauravel como antes. Decisao do usuario: mescla de "instalada ali" com "copiar so por clique".
@Test func singleTargetInstallOutsideDepotIsNotLost() async throws {
    let dir = tmp(), depot = dir.appendingPathComponent(".agents/skills"), claude = dir.appendingPathComponent(".claude/skills")
    let codex = dir.appendingPathComponent(".codex/skills")
    try skillDir(depot, "y"); try skillDir(claude, "pdf"); try skillDir(codex, "foo")
    try FileManager.default.createSymbolicLink(at: claude.appendingPathComponent("foo"), withDestinationURL: depot.appendingPathComponent("foo"))  // prova
    let hp = try #require(try GitTree.sha(of: claude.appendingPathComponent("pdf"))), hf = try #require(try GitTree.sha(of: codex.appendingPathComponent("foo")))
    let roots = [Root(tool: "agents", url: depot, required: true), Root(tool: "claude-code", url: claude), Root(tool: "codex-home", url: codex)]
    let r = SkillScanner.inspect(roots)
    let db = try Database(path: ":memory:")
    let snap = LockFile.Snapshot(version: 3, entries: ["pdf": #"{"source":"a/s","skillFolderHash":"\#(hp)"}"#, "foo": #"{"source":"o/foo","skillFolderHash":"\#(hf)"}"#,
                                                       "y": #"{"source":"o/y"}"#])
    try await db.ingest(r.infos, origins: ["pdf": "a/s", "foo": "o/foo", "y": "o/y"], hashes: ["pdf": hp, "foo": hf], lock: snap, exposures: r.exposures)
    let lost = try await db.restoreCandidates()
    let pdf = try #require(lost["pdf"]?.first), foo = try #require(lost["foo"]?.first)
    #expect(pdf.verified && pdf.outsideDepot && !pdf.autoRestorable)        // instalada so no Claude: nunca restaurar sozinho
    #expect(foo.verified && !foo.outsideDepot && foo.autoRestorable)        // atalho quebrado = vivia no deposito: perdida
    // `lock:` SEMPRE explicito: o padrao e o lock/deposito REAIS do usuario (17/10 este teste gravou ~/.agents/skills/foo)
    let lockURL = dir.appendingPathComponent(".agents/.skill-lock.json"), lock = LockFile(url: lockURL, skillsDir: depot)
    let restored = try await db.restoreVerified(try await db.catalog().filter { ["pdf", "foo"].contains($0.dir) }, lock: lock)
    #expect(restored.restored == ["foo"] && !FileManager.default.fileExists(atPath: depot.appendingPathComponent("pdf").path))

    // lock: com as raizes das ferramentas, "pdf" e instalada fora do deposito, nao orfa, e a poda recusa tira-la
    try Data(#"{"version":3,"skills":{"pdf":{"source":"a/s"},"y":{"source":"o/y"},"gone":{"source":"o/g"},"z":{"source":"o/z"}}}"#.utf8).write(to: lockURL)
    let tools = [claude, codex]
    let d = try lock.drift(toolRoots: tools)
    #expect(d.orphanEntries == ["gone", "z"] && d.elsewhere == ["pdf"])
    let pruned = try lock.repairOrphans(approved: ["pdf", "gone"], backup: Backup(root: dir.appendingPathComponent("bk")), toolRoots: tools)
    #expect(pruned == ["gone"])
}
