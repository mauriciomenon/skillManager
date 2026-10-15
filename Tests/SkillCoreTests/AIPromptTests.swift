import Foundation
import Testing
@testable import SkillCore

/// Prompt traz tarefa, dados e o SKILL.md numa cerca que o texto nao fecha; texto gigante e cortado no teto.
@Test func aiPromptCarriesTaskDataAndCappedText() {
    var i = CatalogItem(key: "/d/foo", name: "foo", kind: .pure, origin: "o/foo", originInherited: false, verified: false, theme: nil, description: "",
                        health: .warn, tools: ["agents", "claude-code"], copies: 1, broken: false, restrictedTo: nil)
    i.dir = "foo"
    let md = "---\nname: foo\n---\n```sh\nls\n```\n"
    let fix = AIPrompt.build(.fix, item: i, issues: [("NO_DESCRIPTION", "bad", "")], skillMD: md)
    #expect(fix.contains("Sem descrição") && fix.contains("`/d/foo`") && fix.contains("claude-code") && fix.contains("````markdown\n" + md))
    let del = AIPrompt.build(.delete, item: i, issues: [], skillMD: String(repeating: "x", count: AIPrompt.maxText + 10))
    #expect(del.contains("NÃO apague") && del.contains("Texto cortado") && !del.contains(String(repeating: "x", count: AIPrompt.maxText + 1)))
}
