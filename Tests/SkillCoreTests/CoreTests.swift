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
