import Foundation
import Testing
@testable import SkillCore

/// Revisao: cabecalho/chave DENTRO de string de varias linhas nao e estrutura. A edicao preserva todo byte fora do alvo ou recusa.
@Test func codexHeaderInsideMultilineStringIsText() throws {
    let src = "developer_instructions = \"\"\"\n[[skills.config]]\npath = \"/x/SKILL.md\"\n\"\"\"\nmodel = \"m\"\n"
    #expect(ToolConfig.codexRefs(src).isEmpty)
    #expect(try ToolConfig.removeCodexRefs(src, paths: ["/x/SKILL.md"]) == src)
    let off = try ToolConfig.addCodexOff(src, paths: ["/x/SKILL.md"])
    #expect(off == src + "\n[[skills.config]]\nenabled = false\npath = \"/x/SKILL.md\"\n")
    #expect(try ToolConfig.removeCodexRefs(off, paths: ["/x/SKILL.md"]) == src)
    #expect(throws: (any Error).self) { try ToolConfig.addCodexOff("a = '''\n[[skills.config]]\n", paths: ["/x/SKILL.md"]) }
}

/// TOML (Vibe): chave entre aspas que e o alvo vale como alvo; com escape recusa; `disabled_skills` dentro de `"""` e texto.
@Test func tomlQuotedKeyAndMultilineString() throws {
    let vibe = ToolConfig.jsonFamily("mistral-vibe")!
    func off(_ s: String) throws -> String {
        String(decoding: try ToolConfig.editJSONOff(Data(s.utf8), names: ["pdf"], off: true, family: vibe), as: UTF8.self)
    }
    let tail = "x = \"\"\"\ndisabled_skills = [\"b\"]\n\"\"\"\n"
    #expect(try off("'disabled_skills' = [\"a\"]\n" + tail) == "'disabled_skills' = [\"a\", \"pdf\"]\n" + tail)
    for bad in ["\"disabled\\u005Fskills\" = [\"a\"]\n", "[disabled_skills]\nx = 1\n", "\"disabled_skills\" . x = 1\n"] {
        #expect(throws: (any Error).self) { try off(bad) }
    }
}
