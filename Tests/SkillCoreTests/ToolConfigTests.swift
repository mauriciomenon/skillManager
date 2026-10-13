import Foundation
import Testing
@testable import SkillCore

@Test func mainConfigsListOnlyExistingFilesAndBackUpWithoutCollision() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("mc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    for p in [".claude/settings.json", ".gemini/settings.json"] {
        let u = home.appendingPathComponent(p)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try p.write(to: u, atomically: true, encoding: .utf8)
    }
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex/config.toml"), withIntermediateDirectories: true)  // pasta, nao arquivo
    let found = ToolConfig.mainConfigs(home: home)
    #expect(found.map(\.lastPathComponent) == ["settings.json", "settings.json"])
    let snap = try Backup(root: home.appendingPathComponent("bk")).snapshot(found, reason: "tool-configs")
    // dois "settings.json" de ferramentas diferentes nao colidem no backup (o caminho e preservado)
    #expect(Set(try FileManager.default.subpathsOfDirectory(atPath: snap.path).filter { $0.hasSuffix("settings.json") }).count == 2)
}

@Test func codexRemovesOnlyTheChosenSkillBlocks() throws {
    let toml = """
    model = "x"

    [[skills.config]]
    enabled = false
    path = "/a/SKILL.md"

    [[skills.config]]
    enabled = false
    path = "/b/SKILL.md"

    [plugins."p@m"]
    enabled = true
    """
    let out = try ToolConfig.removeCodexRefs(toml, paths: ["/a/SKILL.md"])
    #expect(ToolConfig.codexRefs(out).map(\.path) == ["/b/SKILL.md"])
    #expect(out.contains("[plugins.\"p@m\"]\nenabled = true"))
    #expect(out.hasPrefix("model = \"x\"\n"))
}

@Test func claudeRemovesOverrideKeepsFormatAndValidJSON() throws {
    let json = """
    {
      "model": "opus",
      "skillOverrides": {
        "create-skill": "off",
        "keep-me": "off",
        "gone": "off"
      },
      "other": 1
    }
    """
    let out = try ToolConfig.removeClaudeOverrides(json, names: ["gone", "create-skill"])
    #expect(try ToolConfig.claudeOverrides(out) == ["keep-me": "off"])
    #expect(out.contains("    \"keep-me\": \"off\"\n  },"))          // ultima entrada sem virgula
    #expect(out.contains("\"other\": 1"))
    // linha fora do padrao: recusa em vez de adivinhar
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.removeClaudeOverrides("{\"skillOverrides\": {\"a\": \"off\"}}", names: ["a"]) }
}

@Test func claudeOffAddsAndRemovesOverridesKeepingTheRest() throws {
    let json = "{\n  \"model\": \"opus\",\n  \"skillOverrides\": {\n    \"keep\": \"off\"\n  },\n  \"x\": 1\n}\n"
    let off = try ToolConfig.addClaudeOverrides(json, names: ["humanizer", "keep"])
    #expect(try ToolConfig.claudeOverrides(off) == ["keep": "off", "humanizer": "off"])
    #expect(off.contains("\"x\": 1") && off.contains("\"model\": \"opus\""))
    let back = try ToolConfig.removeClaudeOverrides(off, names: ["humanizer"])
    #expect(try ToolConfig.claudeOverrides(back) == ["keep": "off"])
    // settings sem o bloco: cria
    let created = try ToolConfig.addClaudeOverrides("{\n  \"model\": \"opus\"\n}\n", names: ["a"])
    #expect(try ToolConfig.claudeOverrides(created) == ["a": "off"])
    #expect(created.contains("\"model\": \"opus\""))
}

@Test func refsFlagOrphansAndCleanWritesWithBackup() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("tc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let live = home.appendingPathComponent(".codex/skills/live")
    try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
    try "x".write(to: live.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    try "[[skills.config]]\nenabled = false\npath = \"\(live.path)/SKILL.md\"\n\n[[skills.config]]\nenabled = false\npath = \"/sumiu/SKILL.md\"\n"
        .write(to: ToolConfig.codexFile(home: home), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try "{\n  \"skillOverrides\": {\n    \"vive\": \"off\",\n    \"plug:morta\": \"off\"\n  }\n}\n".write(to: ToolConfig.claudeFile(home: home), atomically: true, encoding: .utf8)

    let refs = try ToolConfig.refs(home: home, claudeSkills: ["vive"])
    #expect(refs.filter(\.orphan).map(\.key).sorted() == ["/sumiu/SKILL.md", "plug:morta"])
    let backup = Backup(root: home.appendingPathComponent("bk"))
    #expect(try ToolConfig.clean(refs.filter(\.orphan), backup: backup) == 2)
    #expect(try ToolConfig.refs(home: home, claudeSkills: ["vive"]).filter(\.orphan).isEmpty)
    #expect(try ToolConfig.refs(home: home, claudeSkills: ["vive"]).count == 2)
    #expect(try backup.list().count == 2)
}
