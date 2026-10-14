import Foundation
import Testing
@testable import SkillCore

/// Regressoes da revisao 5 (Codex): comentario TOML depois do cabecalho/valor; `enabled = false # x` conta como desligado.
@Test func codexTomlCommentsAreUnderstood() throws {
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.addCodexOff("[skills] # nota\nconfig = []\n", paths: ["/a/SKILL.md"]) }
    let t = "[[skills.config]]  # x\nenabled = false # desligada\npath = \"/a/SKILL.md\"\n"
    #expect(ToolConfig.codexRefs(t).map(\.enabled) == ["enabled = false"])
    #expect(ToolConfig.stripTomlComment("path = \"/a#b\" # c") == "path = \"/a#b\"")
}

/// Chave recuada dentro de um texto (mapa aninhado) e recusada; bloco `|` e mapa de verdade continuam validos.
@Test func strictHeaderRefusesNestedKeyAfterInlineValue() {
    #expect(SkillDoc.strictHeaderProblem("---\nname: x\ndescription: text\n  nested: value\n---\n") != nil)
    #expect(SkillDoc.strictHeaderProblem("---\nname: x\ndescription: |\n  linha: com dois pontos\n---\n") == nil)
    #expect(SkillDoc.strictHeaderProblem("---\nname: x\nmetadata:\n  a: b\n---\n") == nil)
}

/// Restaurar config: arquivo que mudou depois da previa NAO e sobrescrito.
@Test func configRestoreRefusesWhenCurrentChangedAfterPreview() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("r5-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appendingPathComponent("home"), snap = root.appendingPathComponent("snap")
    for (base, s) in [(home, "{\"a\": 1}"), (snap, "{\"a\": 2}")] {
        let u = base.appendingPathComponent(".claude/settings.json")
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try s.write(to: u, atomically: true, encoding: .utf8)
    }
    let plan = try ConfigRestore.plan(snapshot: snap, home: home)
    try "{\"a\": 9}".write(to: home.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)   // a ferramenta mexeu
    #expect(throws: ToolConfig.EditError.self) { try ConfigRestore.apply(plan, home: home, backup: Backup(root: root.appendingPathComponent("bk"))) }
    #expect(try String(contentsOf: home.appendingPathComponent(".claude/settings.json"), encoding: .utf8) == "{\"a\": 9}")
}

/// XLS: caractere de controle (ESC) num nome nao invalida o XML.
@Test func xlsDropsXmlControlCharacters() {
    #expect(GridExport.xmlEscape("skill\u{1B}name & <x>") == "skillname &amp; &lt;x&gt;")
}
