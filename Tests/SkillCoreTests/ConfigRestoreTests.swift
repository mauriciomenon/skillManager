import Foundation
import Testing
@testable import SkillCore

/// Restaurar config: so arquivos da allowlist e diferentes do atual entram no plano; o diff conta linhas; aplicar grava com backup
/// do atual (desfazivel); JSON invalido no snapshot e recusado.
@Test func configRestorePlansDiffAndAppliesWithBackup() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cr-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appendingPathComponent("home"), snap = root.appendingPathComponent("snap")
    func write(_ base: URL, _ rel: String, _ s: String) throws {
        let u = base.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try s.write(to: u, atomically: true, encoding: .utf8)
    }
    try write(home, ".claude/settings.json", "{\n  \"a\": 1\n}")
    try write(snap, ".claude/settings.json", "{\n  \"a\": 2\n}")
    try write(home, ".codex/config.toml", "x = 1\n")
    try write(snap, ".codex/config.toml", "x = 1\n")          // igual: fora do plano
    try write(snap, ".ssh/config", "nao e config de ferramenta")   // fora da allowlist: ignorado

    let p = try ConfigRestore.plan(snapshot: snap, home: home)
    #expect(p.map(\.rel) == [".claude/settings.json"])
    #expect(p[0].removed == 1 && p[0].added == 1 && p[0].diff == ["-   \"a\": 1", "+   \"a\": 2"])

    let bk = Backup(root: root.appendingPathComponent("bk"))
    #expect(try ConfigRestore.apply(p, home: home, backup: bk) == 1)
    #expect(try String(contentsOf: home.appendingPathComponent(".claude/settings.json"), encoding: .utf8).contains("\"a\": 2"))
    #expect(try !bk.list().isEmpty)                                   // o atual foi guardado antes

    try write(snap, ".claude/settings.json", "{ quebrado")
    let bad = try ConfigRestore.plan(snapshot: snap, home: home)
    #expect(throws: ToolConfig.EditError.self) { try ConfigRestore.apply(bad, home: home, backup: bk) }
}
