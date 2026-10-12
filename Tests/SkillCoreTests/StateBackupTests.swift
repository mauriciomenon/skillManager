import Foundation
import Testing
@testable import SkillCore

/// Apagar o skills.db nao pode perder as DECISOES do usuario: backup em JSON volta o que falta, sem desfazer o que veio depois.
@Test func stateBackupRoundTripsUserDecisionsAndNeverOverwritesOrAcceptsTamperedFiles() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sm-state-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Database(path: ":memory:")
    try await a.setCompat("clawness", tools: ["claude"])
    try await a.setTheme("foo", "dev")
    try await a.approveRoot(path: "/tmp/proj", kind: "project")
    try await a.recordRecovery(kind: "restore", skill: "foo", result: "ok")
    let json = try await a.exportState()
    #expect(StateBackup.isValid(json))

    // banco novo (skills.db apagado): tudo volta; importar de novo nao duplica
    let b = try Database(path: ":memory:")
    let added = try await b.importState(json)
    #expect(added >= 4)
    #expect(try await b.query("SELECT tools FROM skill_compat WHERE skill_name='clawness'").first?["tools"]?.string == "claude")
    #expect(try await b.importState(json) == 0)

    // o que o usuario decidiu DEPOIS do backup vence
    let c = try Database(path: ":memory:")
    try await c.setTheme("foo", "outro")
    try await c.importState(json)
    #expect(try await c.query("SELECT theme FROM skill_theme WHERE dir_name='foo'").first?["theme"]?.string == "outro")

    // arquivo adulterado (coluna/tabela fora da allowlist): recusa e nada entra
    let evil = Data(#"{"version":1,"tables":{"skill_theme":[{"dir_name":"x","kind":"pure","theme":"t","evil) VALUES(1);DROP TABLE setting;--":"1"}]}}"#.utf8)
    await #expect(throws: StateBackup.Invalid.self) { try await Database(path: ":memory:").importState(evil) }
    #expect(!StateBackup.isValid(Data("{}".utf8)) && !StateBackup.isValid(Data(#"{"version":1,"tables":{"setting":[]}}"#.utf8)))

    // via Backup: snapshot datado com o JSON valido
    let snap = try await a.backupState(to: Backup(root: dir.appendingPathComponent("backups")), file: dir.appendingPathComponent("state.json"))
    #expect(FileManager.default.fileExists(atPath: snap.path))
}
