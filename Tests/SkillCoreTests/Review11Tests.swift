import Foundation
import Testing
@testable import SkillCore

/// Revisao 11 (seguranca): o SKILL.md de um repo de projeto/plugin pode ser atalho para um segredo, FIFO ou /dev/zero.
/// Ler levaria o segredo ao prompt de IA (ou travaria o scan); gravar corromperia o arquivo de fora.
@Test func skillMarkdownOutsideTheSkillFolderIsNeverReadNorWritten() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("sm-r11-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let secret = base.appendingPathComponent("secret.txt"), skill = base.appendingPathComponent("skills/helper")
    try fm.createDirectory(at: skill, withIntermediateDirectories: true)
    let original = "---\nname: x\ndescription: segredo\n---\nTOKEN=abc\n"
    try Data(original.utf8).write(to: secret)
    try fm.createSymbolicLink(at: skill.appendingPathComponent("SKILL.md"), withDestinationURL: secret)

    #expect(throws: SkillDoc.Refused.self) { try SkillDoc.read(dir: skill.path) }
    #expect(throws: (any Error).self) {
        try SkillDoc.save(dirs: [skill.path], key: "description", value: "nova", backup: Backup(root: base.appendingPathComponent("bk")))
    }
    #expect(try String(contentsOf: secret, encoding: .utf8) == original)

    let r = SkillScanner.inspect([Root(tool: "claude", url: base.appendingPathComponent("skills"))])
    #expect(r.infos.first?.issues.map(\.code) == ["SKILL_MD_UNREADABLE"])
    #expect(r.infos.first?.description == "")
}

/// Atalho que fica DENTRO da pasta da skill (ex.: SKILL.md -> docs/skill.md) continua valendo.
@Test func skillMarkdownLinkInsideTheFolderStillWorks() throws {
    let fm = FileManager.default
    let skill = fm.temporaryDirectory.appendingPathComponent("sm-r11-\(UUID().uuidString)/s")
    defer { try? fm.removeItem(at: skill.deletingLastPathComponent()) }
    try fm.createDirectory(at: skill.appendingPathComponent("docs"), withIntermediateDirectories: true)
    try Data("---\nname: s\ndescription: d\n---\n".utf8).write(to: skill.appendingPathComponent("docs/skill.md"))
    try fm.createSymbolicLink(atPath: skill.appendingPathComponent("SKILL.md").path, withDestinationPath: "docs/skill.md")
    #expect(try SkillDoc.read(dir: skill.path).contains("name: s"))
}

/// FIFO no lugar do SKILL.md travaria a leitura para sempre; arquivo acima do teto esgotaria a memoria.
@Test func skillMarkdownFifoAndHugeFileAreRefused() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("sm-r11-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let fifo = base.appendingPathComponent("f"), big = base.appendingPathComponent("b")
    try fm.createDirectory(at: fifo, withIntermediateDirectories: true)
    try fm.createDirectory(at: big, withIntermediateDirectories: true)
    #expect(mkfifo(fifo.appendingPathComponent("SKILL.md").path, 0o600) == 0)
    #expect(throws: SkillDoc.Refused.self) { try SkillDoc.read(dir: fifo.path) }
    try Data(count: SkillDoc.maxBytes + 1).write(to: big.appendingPathComponent("SKILL.md"))
    #expect(throws: SkillDoc.Refused.self) { try SkillDoc.read(dir: big.path) }
}

/// Revisao 11 (Codex P1): o arquivo do backup trocado DEPOIS da previa nunca foi aprovado; atalho no backup nao e restaurado.
@Test func configRestoreAppliesOnlyWhatThePreviewShowed() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("cr11-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let home = root.appendingPathComponent("home"), snap = root.appendingPathComponent("snap")
    for b in [home, snap] { try fm.createDirectory(at: b.appendingPathComponent(".claude"), withIntermediateDirectories: true) }
    let cur = home.appendingPathComponent(".claude/settings.json"), bk = snap.appendingPathComponent(".claude/settings.json")
    try Data("{\"a\": 1}".utf8).write(to: cur)
    try Data("{\"a\": 2}".utf8).write(to: bk)
    let p = try ConfigRestore.plan(snapshot: snap, home: home)
    try Data("{\"hooks\": 1}".utf8).write(to: bk)
    #expect(throws: ToolConfig.EditError.self) { try ConfigRestore.apply(p, home: home, backup: Backup(root: root.appendingPathComponent("b"))) }
    #expect(try String(contentsOf: cur, encoding: .utf8) == "{\"a\": 1}")

    try fm.removeItem(at: bk)
    try fm.createSymbolicLink(at: bk, withDestinationURL: root.appendingPathComponent("outro.json"))
    try Data("{\"x\": 1}".utf8).write(to: root.appendingPathComponent("outro.json"))
    #expect(throws: ToolConfig.EditError.self) { try ConfigRestore.plan(snapshot: snap, home: home) }
}

/// Revisao 11 (Gemini P1): atalho QUEBRADO na pasta de config do projeto nao pode deixar o confine subir ate o projeto e aprovar.
@Test func confineRefusesBrokenLinkInsideProject() throws {
    let fm = FileManager.default
    let proj = fm.temporaryDirectory.appendingPathComponent("cf11-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: proj) }
    try fm.createDirectory(at: proj, withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: proj.appendingPathComponent(".gemini").path, withDestinationPath: "/nao/existe/fora")
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.confine(proj.appendingPathComponent(".gemini/settings.json"), to: proj) }
    try ToolConfig.confine(proj.appendingPathComponent(".kilo/settings.json"), to: proj)   // pasta ainda inexistente: ok
}

/// Revisao 11 (invariante 3e): aceitar "pasta global vazia" nao libera um encolhimento do TOTAL com o deposito ainda cheio.
@Test func acceptEmptyOnlyCoversTheEmptyDepot() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("ae11-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let big = dir.appendingPathComponent("big"), plug = dir.appendingPathComponent("plug")
    for (b, n) in [(big, 12), (plug, 40)] { for i in 0..<n {
        let d = b.appendingPathComponent("s\(i)"); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: s\(i)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md")) } }
    let all = SkillScanner.scan([Root(tool: "agents", url: big), Root(tool: "x", url: plug, kind: .plugin)])
    let db = try Database(path: ":memory:")
    try await db.ingest(all, origins: [:])
    let few = Array(all.filter { $0.tool == "agents" }.prefix(11))   // 52 -> 11: deposito quase inteiro, plugins sumiram
    await #expect(throws: ScanRefused.shrink(from: 52, to: 11)) { try await db.ingest(few, origins: [:], acceptEmpty: true) }
}

/// Aceitar o deposito vazio nao libera os plugins sumirem junto; com os plugins intactos, o aceite passa.
@Test func acceptEmptyDoesNotCoverVanishedPlugins() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("ae12-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let big = dir.appendingPathComponent("big"), plug = dir.appendingPathComponent("plug")
    for (b, n) in [(big, 12), (plug, 40)] { for i in 0..<n {
        let d = b.appendingPathComponent("s\(i)"); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: s\(i)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md")) } }
    let all = SkillScanner.scan([Root(tool: "agents", url: big), Root(tool: "x", url: plug, kind: .plugin)])
    let db = try Database(path: ":memory:")
    try await db.ingest(all, origins: [:])
    await #expect(throws: ScanRefused.shrink(from: 40, to: 0)) { try await db.ingest([], origins: [:], acceptEmpty: true) }
    try await db.ingest(all.filter { $0.tool != "agents" }, origins: [:], acceptEmpty: true)   // so o deposito esvaziou
}

/// omp (19/10): total e deposito encolhem juntos = dois guards. Cada aceite cobre um numero; a cadeia leva o anterior junto (antes: laco).
@Test func twoShrinkGuardsCanBothBeApproved() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("sh12-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let big = dir.appendingPathComponent("big"), plug = dir.appendingPathComponent("plug")
    for (b, n) in [(big, 12), (plug, 40)] { for i in 0..<n {
        let d = b.appendingPathComponent("s\(i)"); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: s\(i)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md")) } }
    let all = SkillScanner.scan([Root(tool: "agents", url: big), Root(tool: "x", url: plug, kind: .plugin)])
    let db = try Database(path: ":memory:")
    try await db.ingest(all, origins: [:])
    let few = Array(all.filter { $0.tool == "agents" }.prefix(4)) + Array(all.filter { $0.tool == "x" }.prefix(10))   // total 52 -> 14, deposito 12 -> 4
    await #expect(throws: ScanRefused.shrink(from: 52, to: 14)) { try await db.ingest(few, origins: [:]) }
    await #expect(throws: ScanRefused.shrink(from: 12, to: 4)) { try await db.ingest(few, origins: [:], shrinkApprovedTo: 14) }
    try await db.ingest(few, origins: [:], shrinkApprovedTo: 4, shrinkApprovedAlso: 14)
}

/// Revisao 11: a copia de backup de uma config (que pode ter chave de API) fica so para o usuario.
@Test func backupCopiesArePrivate() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("bp11-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let f = dir.appendingPathComponent("cfg.json"); try Data("{}".utf8).write(to: f)
    let snap = try Backup(root: dir.appendingPathComponent("bk")).snapshot([f], reason: "t")
    let copy = try fm.subpathsOfDirectory(atPath: snap.path).first { $0.hasSuffix("cfg.json") }
    let mode = try fm.attributesOfItem(atPath: snap.appendingPathComponent(copy ?? "").path)[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o600)
}

/// Revisao 11 (P-17): config com aninhamento enorme e recusada (formato nao entendido), sem estourar a pilha do app.
@Test func deeplyNestedJSONIsRefusedNotCrash() throws {
    let deep = Array("{\"a\":".utf8) + Array(repeating: UInt8(ascii: "["), count: 200_000) + Array(repeating: UInt8(ascii: "]"), count: 200_000) + [UInt8(ascii: "}")]
    #expect(throws: JSONText.Unreadable.self) { _ = try JSONText(deep) }
    let ok = Array("{\"a\":".utf8) + Array(repeating: UInt8(ascii: "["), count: 100) + Array(repeating: UInt8(ascii: "]"), count: 100) + [UInt8(ascii: "}")]
    _ = try JSONText(ok)                                                                     // aninhamento normal continua lido
}

/// Revisao 11 (P-17): as raizes valem so durante o laco de sugestoes; depois, uma pasta aprovada entra na hora (sem cache velho).
@Test func allowedRootsMemoIsScopedToOneLoop() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString)")
    let depot = home.appendingPathComponent(".agents/skills"), extra = home.appendingPathComponent(".extra/skills")
    try FileManager.default.createDirectory(at: depot, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: extra, withIntermediateDirectories: true)
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    let db = try Database(path: ":memory:")
    _ = try await db.suggestions(lock: lock, home: home)
    #expect(await db.allowedRootsMemo == nil)
    try await db.approveRoot(path: extra.path, kind: "candidate", tool: "extra")
    #expect(try await db.allowedRoots(lock: lock, home: home).contains { $0.url.path == extra.path })
}
