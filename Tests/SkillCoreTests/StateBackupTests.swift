import Foundation
import Testing
@testable import SkillCore

/// Apagar o skills.db nao pode perder as DECISOES do usuario: backup em JSON volta o que falta, sem desfazer o que veio depois.
@Test func stateBackupRoundTripsUserDecisionsAndNeverOverwritesOrAcceptsTamperedFiles() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sm-state-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("proj"), withIntermediateDirectories: true)
    let a = try Database(path: ":memory:")
    try await a.setCompat("clawness", tools: ["claude"])
    try await a.setTheme("foo", "dev")
    try await a.approveRoot(path: dir.appendingPathComponent("proj").path, kind: "project")
    try await a.recordRecovery(kind: "restore", skill: "foo", result: "ok")
    let json = try await a.exportState()
    #expect(StateBackup.isValid(json))

    // banco novo (skills.db apagado): tudo volta; importar de novo nao duplica
    let b = try Database(path: ":memory:")
    let added = try await b.importState(json)
    #expect(added >= 4)
    #expect(try await b.query("SELECT tools FROM skill_compat WHERE skill_name='clawness'").first?["tools"]?.string == "claude")
    #expect(try await b.importState(json) == 0)

    // caca de 15/10: banco recriado ja com eventos NOVOS (ids 1..k): o historico antigo nao pode ser descartado pela colisao de id
    let hist = try Database(path: ":memory:")
    try await hist.recordRecovery(kind: "novo", skill: "x", result: "ok")
    try await hist.importState(json)
    #expect(try await hist.query("SELECT COUNT(*) AS n FROM recovery_history").first?["n"]?.int == 2)
    try await hist.importState(json)
    #expect(try await hist.query("SELECT COUNT(*) AS n FROM recovery_history").first?["n"]?.int == 2)   // sem duplicar

    // o que o usuario decidiu DEPOIS do backup vence
    let c = try Database(path: ":memory:")
    try await c.setTheme("foo", "outro")
    try await c.importState(json)
    #expect(try await c.query("SELECT theme FROM skill_theme WHERE dir_name='foo'").first?["theme"]?.string == "outro")

    // arquivo adulterado (coluna/tabela fora da allowlist): recusa e nada entra
    let evil = Data(#"{"version":1,"tables":{"skill_theme":[{"dir_name":"x","kind":"pure","theme":"t","evil) VALUES(1);DROP TABLE setting;--":"1"}]}}"#.utf8)
    await #expect(throws: StateBackup.Invalid.self) { try await Database(path: ":memory:").importState(evil) }
    #expect(!StateBackup.isValid(Data("{}".utf8)) && !StateBackup.isValid(Data(#"{"version":1,"tables":{"setting":[]}}"#.utf8)))

    // revisao externa: JSON hostil nao abre pasta que o usuario nunca aprovou, nem planta passo de link "desfazivel"
    let hostile = Data(#"""
    {"version":1,"tables":{
      "approved_root":[{"path":"/","kind":"candidate","added_at":"x"},{"path":"\#(NSHomeDirectory())","kind":"project","added_at":"x"},
                       {"path":"/nao/existe","kind":"candidate","added_at":"x"},{"path":"relativo","kind":"project","added_at":"x"}],
      "recovery_history":[{"id":999,"ts":"2026-01-01T00-00-00Z","kind":"link-create","skill":"x","source_path":"/etc","dest_path":"/etc","evidence":"/Users/x/.bob/skills/x","result":"applied"}]}}
    """#.utf8)
    let h = try Database(path: ":memory:")
    try await h.importState(hostile)
    let roots = try await h.query("SELECT COUNT(*) AS n FROM approved_root").first?["n"]?.int
    #expect(roots == 0)                                                       // nenhuma das 4 raizes entra
    let undoable = try await h.lastLinkBatch()
    #expect(undoable.isEmpty)                                                 // historico importado e so informativo
    #expect(try await h.query("SELECT result FROM recovery_history").first?["result"]?.string == "imported")

    // revisao de seguranca: `trash-*` forjado tambem e neutralizado (antes so `link-*`), e o desfazer nao move nada fora da Lixeira
    let trashForged = Data(#"{"version":1,"tables":{"recovery_history":[{"id":1000,"ts":"2026-01-01T00-00-00Z","kind":"trash-copy","skill":"x","source_path":"/Users/x/.bob/skills/x","dest_path":"/etc/passwd","batch":"b","result":"applied"}]}}"#.utf8)
    let t = try Database(path: ":memory:")
    try await t.importState(trashForged)
    let trashBatch = try await t.lastTrashBatch()
    #expect(trashBatch.isEmpty)
    #expect(try await t.query("SELECT result FROM recovery_history").first?["result"]?.string == "imported")

    // via Backup: snapshot datado com o JSON valido
    let snap = try await a.backupState(to: Backup(root: dir.appendingPathComponent("backups")), file: dir.appendingPathComponent("state.json"))
    #expect(FileManager.default.fileExists(atPath: snap.path))
}
