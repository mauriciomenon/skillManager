import Foundation
import Testing
@testable import SkillCore

private func item(_ dir: String, kind: SkillKind = .pure, issue: String?, health: CatalogItem.Health = .warn) -> CatalogItem {
    var i = CatalogItem(key: "/d/\(dir)", name: dir, kind: kind, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                        health: health, tools: ["agents"], copies: 1, broken: false, restrictedTo: nil)
    i.dir = dir; i.topIssue = issue
    return i
}

/// Orcamento: so conta o que a ferramenta CARREGA (desligada na config fica de fora) e so avisa acima de um limite definido.
@Test func budgetCountsOnlyLoadedSkillsAndFlagsOverLimit() {
    func it(_ n: String, _ desc: String, _ tools: [String], off: Set<String> = []) -> CatalogItem {
        var i = CatalogItem(key: "/d/\(n)", name: n, kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil, description: desc,
                            health: .ok, tools: tools, copies: 1, broken: false, restrictedTo: nil)
        i.configOff = off
        return i
    }
    let big = String(repeating: "x", count: 392)                    // (4 + 392 + 8) / 4 = 101 tokens
    let items = [it("aaaa", big, ["claude-code", "codex"]), it("bbbb", big, ["claude-code", "codex"], off: ["codex"])]
    #expect(Budget.total(items, tool: "claude-code") == 202 && Budget.total(items, tool: "codex") == 101)
    let over = Budget.overLimit(items, limits: ["claude-code": 150, "codex": 150, "bob": 0])
    #expect(over.map(\.tool) == ["claude-code"] && over[0].total == 202)
}

/// Mesmo nome, conteudo diferente: so conta quando os hashes diferem; plugin e item sem hash ficam de fora.
@Test func sameNameDifferentContentFindsDivergentCopies() {
    func it(_ key: String, _ dir: String, _ h: String?, kind: SkillKind = .pure) -> CatalogItem {
        var i = CatalogItem(key: key, name: dir, kind: kind, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                            health: .ok, tools: ["agents"], copies: 1, broken: false, restrictedTo: nil)
        i.dir = dir; i.contentHash = h
        return i
    }
    let g = IssueGuide.sameNameDifferentContent([it("/a/x", "x", "h1"), it("/b/x", "x", "h2"), it("/c/y", "y", "h3"), it("/d/y", "y", "h3"),
                                                 it("/e/p", "p", "h4", kind: .plugin), it("/f/p", "p", "h5", kind: .plugin), it("/g/z", "z", nil)])
    #expect(g.map(\.name) == ["x"] && g[0].items.count == 2)
}

/// O cache de `container`/`bundledIn` (preenchido pelo catalogo) da o mesmo resultado que o calculo pelo caminho.
@Test func cachedPathFactsMatchComputed() {
    var p = CatalogItem(key: "/x/plugins/cache/mkt/discord/1.2.0/skills/access", name: "access", kind: .plugin, origin: nil, originInherited: false,
                        verified: false, theme: nil, description: "", health: .ok, tools: ["claude-code"], copies: 1, broken: false, restrictedTo: nil)
    var s = CatalogItem(key: "/h/.codex/skills/.system/tool", name: "tool", kind: .pure, origin: nil, originInherited: false,
                        verified: false, theme: nil, description: "", health: .ok, tools: ["codex"], copies: 1, broken: false, restrictedTo: nil)
    let before = (p.container, p.provenance, s.bundledIn, s.provenance)
    p.cachePathFacts(); s.cachePathFacts()
    #expect(before.0 == "discord" && p.container == before.0 && p.provenance == before.1)
    #expect(before.2 == "codex" && s.bundledIn == before.2 && s.provenance == before.3)
}

/// Todo tipo de problema conhecido diz o que o APP faz; lote de "usar nome da pasta" so onde e seguro; grupos com "bad" primeiro.
@Test func everyIssueSaysWhatTheAppDoesAndBulkNameFixIsSafe() {
    let codes = ["HEAVY_DESC", "LONG_DESC", "NO_DESCRIPTION", "BAD_NAME", "NAME_TOO_LONG", "NAME_MISMATCH", "YAML_INVALID",
                 "BROKEN_LINK", "NO_SKILL_MD", "SKILL_MD_UNREADABLE", "CONTAINER"]
    for c in codes { #expect(!IssueGuide.appDoes(c).isEmpty && IssueGuide.guide(c).title != c, "\(c) sem explicação") }
    #expect(IssueGuide.appFix("NAME_MISMATCH") == .useFolderName && IssueGuide.appFix("BROKEN_LINK") == .links)

    #expect(IssueGuide.folderNameFixable(item("my-skill", issue: "NAME_MISMATCH")))
    #expect(!IssueGuide.folderNameFixable(item("My Skill", issue: "NAME_MISMATCH")))              // pasta fora do padrao: viraria BAD_NAME
    #expect(!IssueGuide.folderNameFixable(item("plug-skill", kind: .plugin, issue: "NAME_MISMATCH")))   // update do plugin desfaria

    let g = IssueGuide.groups([item("a", issue: "HEAVY_DESC"), item("b", issue: "HEAVY_DESC"), item("c", issue: "BROKEN_LINK", health: .bad),
                               item("d", issue: nil, health: .ok)])
    #expect(g.map(\.code) == ["BROKEN_LINK", "HEAVY_DESC"] && g[1].items.count == 2)
}
