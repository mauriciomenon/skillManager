import Foundation
import Testing
@testable import SkillCore

/// Revisao 9 (Codex): so os casos de base que reproduzem cada achado.

/// P1: `clean` de entrada de config de PROJETO cujo arquivo e atalho para fora do projeto: recusa e o alvo fica intacto.
@Test func cleanRefusesProjectConfigLinkedOutside() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("r9-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let fm = FileManager.default, proj = base.appendingPathComponent("p"), outside = base.appendingPathComponent("fora")
    try fm.createDirectory(at: outside, withIntermediateDirectories: true)
    try fm.createDirectory(at: proj, withIntermediateDirectories: true)
    let src = #"{"skills": {"disabled": ["a"]}}"#
    try src.write(to: outside.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    try fm.createSymbolicLink(at: proj.appendingPathComponent(".gemini"), withDestinationURL: outside)
    let r = ConfigRef(kind: .jsonOff, file: proj.appendingPathComponent(".gemini/settings.json").path, key: "a", value: "disabled", orphan: true,
                      family: "gemini-cli", project: proj.path)
    #expect(throws: (any Error).self) { try ToolConfig.clean([r], backup: Backup(root: base.appendingPathComponent("bk"))) }
    #expect(try String(contentsOf: outside.appendingPathComponent("settings.json"), encoding: .utf8) == src)
}

/// P1: `[skills]` + `"config" = []` e `skills.config` escrito de outro jeito: desligar recusa.
@Test func codexQuotedSkillsConfigIsRefused() {
    for src in ["[skills]\n\"config\" = []\n", "[ skills ]\nconfig = []\n", "skills . config = 1\n", "\"skills\".config = 1\n", "[[skills]]\nconfig = []\n"] {
        #expect(throws: (any Error).self) { try ToolConfig.addCodexOff(src, paths: ["/x/SKILL.md"]) }
    }
    // Devin D6/D7: `[[ skills.config ]]` e `path = '...'` sao validos e lidos; `path2` nao e `path`
    let refs = ToolConfig.codexRefs("[[ skills.config ]]\npath2 = \"/z\"\npath = '/a/SKILL.md'\nenabled = false\n")
    #expect(refs.map(\.path) == ["/a/SKILL.md"] && refs.map(\.enabled) == ["enabled = false"])
}

/// P1: `[` dentro de valor de varias linhas nao termina o bloco; subtabela do bloco (`[skills.config.x]`) e recusada.
@Test func codexBlockWithMultilineArray() throws {
    let src = "[[skills.config]]\npath = \"/a/SKILL.md\"\nenabled = false\nextra = [\n  [1, 2],\n  [3, 4]\n]\n\n[[skills.config]]\npath = \"/b/SKILL.md\"\nenabled = false\n"
    #expect(try ToolConfig.removeCodexRefs(src, paths: ["/a/SKILL.md"]) == "[[skills.config]]\npath = \"/b/SKILL.md\"\nenabled = false\n")
    #expect(throws: (any Error).self) { try ToolConfig.removeCodexRefs("[[skills.config]]\npath = \"/a/SKILL.md\"\n[skills.config.x]\ny = 1\n", paths: ["/a/SKILL.md"]) }
}

/// P1: nome/caminho com caractere de controle (DEL, ESC) daria TOML/YAML invalido: recusa.
@Test func controlCharsRefusedInTomlAndYaml() {
    #expect(throws: (any Error).self) { try ToolConfig.addCodexOff("", paths: ["/a\u{7F}/SKILL.md"]) }
    for f in ["mistral-vibe", "hermes-agent"] {
        #expect(throws: (any Error).self) { try ToolConfig.editJSONOff(nil, names: ["a\u{7F}b"], off: true, family: ToolConfig.jsonFamily(f)!) }
    }
}

/// P2: a pasta em `ignoredSkillsLocations` pode ser a PROPRIA pasta da skill.
@Test func copilotIgnoredLocationEqualToSkillDir() throws {
    let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("r9i-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    for d in [".copilot", ".agents/skills/pdf"] { try FileManager.default.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true) }
    try #"{"ignoredSkillsLocations": ["~/.agents/skills/pdf"]}"#.write(to: home.appendingPathComponent(".copilot/settings.json"), atomically: true, encoding: .utf8)
    var i = CatalogItem(key: home.appendingPathComponent(".agents/skills/pdf").path, name: "pdf", kind: .pure, origin: nil, originInherited: false, verified: false,
                        theme: nil, description: "", health: .ok, tools: ["agents", "github-copilot"], copies: 1, broken: false, restrictedTo: nil)
    i.dir = "pdf"
    #expect(ToolConfig.ignoredByLocation(i, refs: ToolConfig.jsonRefs(home: home, seen: [:]).refs))
}

/// P2: tirar o UNICO bloco do Codex (sem linha em branco antes) deixa o arquivo vazio, sem falhar a conferencia.
@Test func codexRemoveOnlyBlock() throws {
    #expect(try ToolConfig.removeCodexRefs("[[skills.config]]\nenabled = false\npath = \"/a/SKILL.md\"\n", paths: ["/a/SKILL.md"]) == "")
}
