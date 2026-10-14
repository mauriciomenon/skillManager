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
