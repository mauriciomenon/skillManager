import Foundation
import Testing
@testable import SkillCore

private func item(_ n: String, tools: [String], restricted: [String]? = nil, kind: SkillKind = .pure) -> CatalogItem {
    var i = CatalogItem(key: "/d/\(n)", name: n, kind: kind, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                        health: .ok, tools: tools, copies: 1, broken: false, restrictedTo: restricted)
    i.dir = n
    return i
}

/// Grade em tres estados (pedido do usuario 14/10): clique ligada -> desligada na config -> removida -> ligada. Desligar NUNCA remove;
/// remover so no estado seguinte; ferramenta que le a pasta global direto nao pode ser "removida" sozinha; protegida e restricao recusam.
@Test func gridThreeStatesNeverRemoveOnTheFirstClick() {
    #expect(ToolGrid.next(.on) == .off && ToolGrid.next(.off) == .removed && ToolGrid.next(.removed) == .on)
    let a = item("a", tools: ["agents", "claude-code", "codex", "bob"])
    var p = item("p", tools: ["agents", "bob"]); p.isProtected = true
    let r = item("r", tools: ["agents"], restricted: ["bob"])
    var off = item("o", tools: ["agents", "claude-code", "bob"]); off.configOff = ["claude-code"]
    let direct: Set<String> = ["claude-code", "codex", "gemini"]
    let wanted: [String: [String: ToolGrid.Want]] = [
        a.key: ["claude-code": .off, "codex": .removed, "bob": .off, "augment": .on],
        p.key: ["bob": .removed],
        r.key: ["augment": .on, "bob": .on],
        off.key: ["claude-code": .on, "bob": .removed],
    ]
    let plan = ToolGrid.plan([a, p, r, off], wanted: wanted, direct: direct)
    #expect(plan.configOff == ["claude-code": [a.key]])
    #expect(plan.configOn == ["claude-code": [off.key]])
    #expect(plan.links == [a.key: ["augment"], r.key: ["bob"]])
    #expect(plan.removals == ["bob": ["o"]])                      // so o segundo estado remove
    // bob sem config: desligar recusa (nao vira remover); codex le a global direto: remover recusa; protegida; fora da restricao
    #expect(plan.refused.count == 4)
    #expect(ToolGrid.cell(off, "claude-code") == .configOff && ToolGrid.cell(a, "augment") == .absent)
}
