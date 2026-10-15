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

/// YAML (Hermes): texto de `|`/`>` e de string entre aspas de varias linhas nao e chave/item/comentario; o que falta entra DEPOIS dele.
@Test func yamlBlockAndMultilineQuotedScalarsAreText() throws {
    let hermes = ToolConfig.jsonFamily("hermes-agent")!
    func off(_ s: String) throws -> String {
        String(decoding: try ToolConfig.editJSONOff(Data(s.utf8), names: ["pdf"], off: true, family: hermes), as: UTF8.self)
    }
    let add = "  disabled:\n  - pdf\n"
    let block = "skills:\n  custom: |-\n    disabled:\n    - fake\n\n    # nao e comentario\nother: 1\n"
    #expect(try off(block) == "skills:\n  custom: |-\n    disabled:\n    - fake\n\n    # nao e comentario\n" + add + "other: 1\n")
    let quoted = "skills:\n  note: \"um\n  disabled: [fake]\n  # dois\"\n  x: 'a\n  b'''\nother: 1\n"
    #expect(try off(quoted) == quoted.replacingOccurrences(of: "other: 1\n", with: add + "other: 1\n"))
    for bad in ["skills:\n  note: \"aberta\n", "skills:\n  custom: |x\n    a\n", "skills:\n  note: 'a\n  b' c\n"] {
        #expect(throws: (any Error).self) { try off(bad) }
    }
    // caca de 15/10: tab depois do ":" e YAML valido; o arquivo inteiro era recusado ("raiz nao e mapa")
    #expect(try off("model:\tx\nskills:\n  disabled: []\n").contains("pdf"))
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
