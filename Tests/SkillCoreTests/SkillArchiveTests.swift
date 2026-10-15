import Foundation
import Testing
@testable import SkillCore

private func setup() throws -> (base: URL, lock: LockFile) {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("sa-\(UUID().uuidString)")
    let skills = base.appendingPathComponent("skills")
    for (n, body) in [("a", "---\nname: a\ndescription: faz a\n---\ncorpo"), ("big", "---\nname: big\ndescription: grande\n---\n" + String(repeating: "x", count: SkillArchive.maxText))] {
        try fm.createDirectory(at: skills.appendingPathComponent(n), withIntermediateDirectories: true)
        try Data(body.utf8).write(to: skills.appendingPathComponent("\(n)/SKILL.md"))
        try Data("outro".utf8).write(to: skills.appendingPathComponent("\(n)/extra.txt"))
    }
    let lock = base.appendingPathComponent("l.json")
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a","sourceUrl":"https://x/o/a","skillPath":"skills/a/SKILL.md","skillFolderHash":"h1"},"big":{"source":"o/big"}}}"#.utf8).write(to: lock)
    return (base, LockFile(url: lock, skillsDir: skills))
}

/// `update` que apaga a pasta de uma skill: o relatorio diz qual sumiu (e o arquivo de antes ja foi gravado).
@Test func updateReportsSkillThatVanished() async throws {
    let (base, lf) = try setup()
    defer { try? FileManager.default.removeItem(at: base) }
    let exe = base.appendingPathComponent("bin/skills")
    try FileManager.default.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nrm -rf '\(lf.skillsDir.appendingPathComponent("a").path)'\n".utf8).write(to: exe)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let r = try await GuardedRun.run(try SkillsCommands.update(names: ["a", "big"]), launcher: SkillsLauncher(kind: .installed, argv: [exe.path], origin: "teste", version: "1.0.0"),
                                     lock: lf, backup: Backup(root: base.appendingPathComponent("bk")), archive: base.appendingPathComponent("arch"))
    #expect(r.archived.count == 2 && r.missingAfter.map(\.name) == ["a"])
}

/// Registro com os campos do lock e o texto do SKILL.md; acima do teto so metadados.
@Test func archiveRecordsLockFieldsAndRespectsCap() throws {
    let (base, lf) = try setup()
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("arch")
    let files = try SkillArchive.save(["a", "big"], op: "update", lock: lf, root: root)
    #expect(files.count == 2)
    let a = try #require(try SkillArchive.list("a", root: root).first?.record)
    #expect(a.source == "o/a" && a.sourceUrl == "https://x/o/a" && a.skillPath == "skills/a/SKILL.md" && a.skillFolderHash == "h1")
    #expect(a.description == "faz a" && a.skillMD?.hasSuffix("corpo") == true && a.contentHash != nil && a.op == "update")
    let big = try #require(try SkillArchive.list("big", root: root).first?.record)
    #expect(big.skillMD == nil && big.skillMDBytes! > SkillArchive.maxText && big.note != nil && big.source == "o/big")
    #expect(throws: (any Error).self) { try SkillArchive.save(["../x"], op: "remove", lock: lf, root: root) }   // nome nunca sai da pasta
}

/// Maquina nova (sem lock, pasta global vazia): o primeiro `add` roda e cria o lock. Sem lock COM skills na pasta: recusa (12/10).
@Test func firstAddRunsOnFreshMachineButMissingLockWithSkillsIsRefused() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("fresh-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let lf = LockFile(url: base.appendingPathComponent("l.json"), skillsDir: base.appendingPathComponent("skills"))
    let exe = base.appendingPathComponent("bin/skills")
    try fm.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nmkdir -p '\(lf.skillsDir.path)/a'\nprintf -- '---\\nname: a\\ndescription: d\\n---\\n' > '\(lf.skillsDir.path)/a/SKILL.md'\nprintf '{\"version\":3,\"skills\":{\"a\":{\"source\":\"o/a\"}}}' > '\(lf.url.path)'\n".utf8).write(to: exe)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let launcher = SkillsLauncher(kind: .installed, argv: [exe.path], origin: "teste", version: "1.0.0")
    let r = try await GuardedRun.run(try SkillsCommands.add(source: "o/a"), launcher: launcher, lock: lf, backup: Backup(root: base.appendingPathComponent("bk")))
    #expect(r.backup == nil && !r.suspect && r.missingAfter.isEmpty)
    try fm.removeItem(at: lf.url)   // lock some com a skill ainda na pasta
    // o app JA viu um lock (baseline 1): lock sumido com skills na pasta = o incidente de 12/10, recusa
    await #expect(throws: (any Error).self) { try await GuardedRun.run(try SkillsCommands.add(source: "o/b"), launcher: launcher, lock: lf, backup: Backup(root: base.appendingPathComponent("bk")), baseline: 1) }
    // nunca viu lock (skills postas a mao): roda e cria o lock (antes: "restaure o lock" sem lock nenhum)
    #expect(!(try await GuardedRun.run(try SkillsCommands.add(source: "o/b"), launcher: launcher, lock: lf, backup: Backup(root: base.appendingPathComponent("bk")))).suspect)
}

/// Caca de 15/10 (C2): o CLI troca o lock por uma PASTA; restaurar falha (EISDIR). Antes o erro saia do GuardedRun e o comando que
/// JA rodou aparecia como "recusado"; agora volta o relatorio com `restoreError`.
@Test func failedAutoRestoreIsReportedNotThrown() async throws {
    let (base, lf) = try setup()
    defer { try? FileManager.default.removeItem(at: base) }
    let exe = base.appendingPathComponent("bin/skills")
    try FileManager.default.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nrm -f '\(lf.url.path)'\nmkdir '\(lf.url.path)'\n".utf8).write(to: exe)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let r = try await GuardedRun.run(try SkillsCommands.update(names: ["a"]), launcher: SkillsLauncher(kind: .installed, argv: [exe.path], origin: "teste", version: "1.0.0"),
                                     lock: lf, backup: Backup(root: base.appendingPathComponent("bk")))
    #expect(r.restoreError != nil && !r.restored && r.backup != nil)
}

/// Token do GitHub: padrao DESLIGADO (o app nao precisa dele); so com a opcao ligada vai para o binario confiavel (15/10).
@Test func githubTokenIsNotForwardedUnlessTheUserEnablesIt() async throws {
    let (base, lf) = try setup()
    defer { try? FileManager.default.removeItem(at: base) }
    let exe = base.appendingPathComponent("bin/skills")
    try FileManager.default.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\necho \"T=[${GITHUB_TOKEN:-}]\"\n".utf8).write(to: exe)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let l = SkillsLauncher(kind: .installed, argv: [exe.path], origin: "teste", version: "1.0.0")
    for (on, want) in [(false, "T=[]"), (true, "T=[abc]")] {
        let r = try await GuardedRun.run(try SkillsCommands.update(names: ["a"]), launcher: l, lock: lf, backup: Backup(root: base.appendingPathComponent("bk")),
                                         forwardGitHubToken: on, env: ["GITHUB_TOKEN": "abc", "PATH": "/usr/bin:/bin"])
        #expect(r.output.stdout.contains(want), "\(on): \(r.output.stdout)")
    }
}
