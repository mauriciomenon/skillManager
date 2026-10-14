import Foundation
import Testing
@testable import SkillCore

/// Defesa em profundidade: mesmo um registro `applied` legitimo de Lixeira so desfaz se o destino esta DENTRO da Lixeira e a origem numa pasta permitida.
@Test func undoNeverMovesAnythingFromOutsideTheTrashOrIntoUnapprovedFolders() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-undo-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: home.appendingPathComponent(".agents/skills"))
    let aug = home.appendingPathComponent(".augment/skills"); try fm.createDirectory(at: aug, withIntermediateDirectories: true)
    let notTrash = home.appendingPathComponent("fora-da-lixeira.txt"); try Data("dado".utf8).write(to: notTrash)
    let db = try Database(path: ":memory:")
    // linha `applied` gravada (como se fosse do app) com destino FORA da Lixeira
    try await db.recordRecovery(kind: "trash-copy", skill: "x", source: aug.appendingPathComponent("x").path, dest: notTrash.path, result: "applied", batch: "b1")
    let u = try await db.undoLastBatch(lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(u.trash == 0 && u.refused == 1)
    #expect(fm.fileExists(atPath: notTrash.path) && !fm.fileExists(atPath: aug.appendingPathComponent("x").path))   // nada foi movido
}

/// Quem gerencia cada ferramenta (brew, npm, bun, instalador proprio, app...) lido do caminho resolvido do executavel.
@Test func toolManagerIsDetectedFromTheResolvedBinaryPath() throws {
    let h = "/Users/x"
    #expect(ToolDetect.classify(resolved: "/opt/homebrew/Cellar/codex/1.0/bin/codex", home: h) == "Homebrew")
    #expect(ToolDetect.classify(resolved: "\(h)/.bun/install/global/node_modules/x/bin.js", home: h) == "bun")
    #expect(ToolDetect.classify(resolved: "\(h)/.npm-global/lib/node_modules/@a/b/cli.js", home: h) == "npm (global)")
    #expect(ToolDetect.classify(resolved: "\(h)/.local/share/claude/versions/2.1/claude", home: h).hasPrefix("instalador próprio"))
    #expect(ToolDetect.classify(resolved: "/Applications/Cursor.app/Contents/MacOS/Cursor", home: h) == "app (.app)")
    #expect(ToolDetect.classify(resolved: "/usr/local/bin/x", home: h).hasPrefix("caminho solto"))

    // achado de verdade num PATH controlado; e "nao encontrada" quando nao existe
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-ti-\(UUID().uuidString)"); let bin = home.appendingPathComponent("bin")
    try fm.createDirectory(at: bin, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: home) }
    let exe = bin.appendingPathComponent("claude")
    try Data("#!/bin/sh\n".utf8).write(to: exe); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let claude = try #require(Harnesses.everything.first { $0.id == "claude-code" })
    let found = ToolDetect.info(claude, env: ["PATH": bin.path], home: home, includeSystemDirs: false)
    #expect(found.found?.lastPathComponent == "claude" && found.manager.hasPrefix("caminho solto"))
    let missing = ToolDetect.info(claude, env: ["PATH": "/nao/existe"], home: home, includeSystemDirs: false)
    #expect(missing.found == nil && missing.manager.hasPrefix("não encontrada"))
}

/// "Remover as skills desta ferramenta" do jeito certo por tipo de instalacao: atalho some, copia vai para a Lixeira, pasta propria so se
/// marcada, ferramenta que le a pasta global direto nao tem o que desmarcar. A pasta global e o lock NUNCA mudam.
@Test func removingASkillsFromOneToolDoesTheRightThingPerInstallKindAndIsUndoable() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-tr-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    func folder(_ root: URL, _ n: String, body: String = "corpo") throws {
        let d = root.appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n\(body)\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let aug = home.appendingPathComponent(".augment/skills")
    try folder(depot, "a"); try folder(depot, "b"); try fm.createDirectory(at: aug, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: aug.appendingPathComponent("a"), withDestinationURL: depot.appendingPathComponent("a"))     // atalho
    try folder(aug, "b")                                                                                                       // copia IDENTICA
    try folder(aug, "own", body: "so existe aqui")                                                                             // pasta propria
    try fm.createSymbolicLink(at: aug.appendingPathComponent("gone"), withDestinationURL: home.appendingPathComponent("nada")) // quebrado

    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)

    let plan = try await db.toolRemovalPlan(tool: "augment", lock: lock)
    let byDir = Dictionary(uniqueKeysWithValues: plan.entries.map { ($0.dir, $0.action) })
    #expect(byDir == ["a": .removeLink, "b": .trashCopy, "own": .trashOwnFolder, "gone": .removeBrokenLink])

    // ferramenta universal (le a pasta global direto): nada a desmarcar por skill
    let codex = try await db.toolRemovalPlan(tool: "codex", lock: lock)
    #expect(!codex.entries.isEmpty && codex.entries.allSatisfy { $0.action == .cannot })

    // aplica SEM a pasta propria; ela fica
    let res = try await db.applyToolRemoval(plan, include: [.removeLink, .removeBrokenLink, .trashCopy], lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(res.linksRemoved == 2 && res.trashed == 1 && res.refused.isEmpty)
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("a").path)) == nil)
    #expect(!fm.fileExists(atPath: aug.appendingPathComponent("b").path) && fm.fileExists(atPath: aug.appendingPathComponent("own/SKILL.md").path))
    #expect(fm.fileExists(atPath: depot.appendingPathComponent("a/SKILL.md").path) && fm.fileExists(atPath: depot.appendingPathComponent("b/SKILL.md").path))   // global intacta

    // desfazer a leva inteira: atalhos e copia voltam
    let undo = try await db.undoLastBatch(lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(undo.links == 2 && undo.trash == 1 && undo.refused == 0)
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("a").path)) != nil && fm.fileExists(atPath: aug.appendingPathComponent("b/SKILL.md").path))

    // a copia mudou DEPOIS do plano: nao e mais identica -> recusa e nao move nada
    try Data("---\nname: b\ndescription: d\n---\nEDITADA\n".utf8).write(to: aug.appendingPathComponent("b/SKILL.md"))
    let r2 = try await db.applyToolRemoval(plan, include: [.trashCopy], lock: lock, home: home, trash: home.appendingPathComponent("app-trash"))
    #expect(r2.trashed == 0 && r2.refused.count == 1 && fm.fileExists(atPath: aug.appendingPathComponent("b/SKILL.md").path))
}
