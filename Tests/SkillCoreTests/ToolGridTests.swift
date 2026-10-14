import Foundation
import Testing
@testable import SkillCore

private func item(_ n: String, tools: [String], restricted: [String]? = nil, kind: SkillKind = .pure) -> CatalogItem {
    var i = CatalogItem(key: "/d/\(n)", name: n, kind: kind, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                        health: .ok, tools: tools, copies: 1, broken: false, restrictedTo: restricted)
    i.dir = n
    return i
}

/// Cada celula marcada vira a acao certa: atalho onde a ferramenta tem pasta propria, config onde ela le a pasta global direto,
/// e recusa (com motivo) para protegida, fora da restricao ou ferramenta sem config por skill.
@Test func gridPlansLinksConfigAndRefusals() {
    let a = item("a", tools: ["agents", "claude-code", "codex", "bob"])
    var p = item("p", tools: ["agents", "bob"]); p.isProtected = true
    let r = item("r", tools: ["agents"], restricted: ["bob"])
    var off = item("o", tools: ["agents", "claude-code"]); off.configOff = ["claude-code"]
    let direct: Set<String> = ["claude-code", "codex", "gemini"]
    let wanted: [String: [String: Bool]] = [
        a.key: ["claude-code": false, "codex": false, "bob": false, "augment": true, "gemini": false],
        p.key: ["bob": false],
        r.key: ["augment": true, "bob": true],
        off.key: ["claude-code": true],
    ]
    let plan = ToolGrid.plan([a, p, r, off], wanted: wanted, direct: direct)
    #expect(plan.configOff == ["claude-code": [a.key], "codex": [a.key]])
    #expect(plan.configOn == ["claude-code": [off.key]])
    #expect(plan.links[a.key]?.remove == ["bob"] && plan.links[a.key]?.add == ["augment"])
    #expect(plan.links[r.key]?.add == ["bob"])
    #expect(plan.refused.count == 2)   // protegida e fora da restricao; gemini ja estava desligada (nada a fazer)
    // religar na config tambem respeita a restricao
    var ro = item("ro", tools: ["agents", "claude-code"], restricted: ["bob"]); ro.configOff = ["claude-code"]
    let rp = ToolGrid.plan([ro], wanted: [ro.key: ["claude-code": true]], direct: direct)
    #expect(rp.configOn.isEmpty && rp.refused.count == 1)
    // ferramenta que le a pasta global direto e NAO tem config por skill: recusa com motivo
    #expect(ToolGrid.plan([item("g", tools: ["agents", "gemini"])], wanted: ["/d/g": ["gemini": false]], direct: direct).refused.count == 1)
    #expect(ToolGrid.cell(off, "claude-code") == .configOff && ToolGrid.cell(a, "augment") == .absent)
}
