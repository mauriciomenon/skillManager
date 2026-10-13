import Foundation
import Testing
@testable import SkillCore

private func item(_ n: String, health: CatalogItem.Health = .ok, origin: String? = nil, theme: String? = nil) -> CatalogItem {
    var i = CatalogItem(key: "/x/\(n)", name: n, kind: .pure, origin: origin, originInherited: false, verified: false, theme: theme,
                        description: "d", health: health, tools: ["claude-code"], copies: 1, broken: false, restrictedTo: nil)
    i.dir = n
    return i
}

@Test func groupingOrdersWorstHealthFirstAndUnknownLast() {
    let items = [item("a"), item("b", health: .bad), item("c", health: .warn)]
    #expect(Grouping.health.groups(items).map(\.title) == ["Problema", "Atenção", "Saudável"])
    let byOrigin = Grouping.origin.groups([item("a"), item("b", origin: "o/r"), item("c", origin: "o/r")])
    #expect(byOrigin.map(\.title) == ["npx skills · o/r", "origem desconhecida"])
    #expect(byOrigin.first?.items.map(\.name) == ["b", "c"])
    #expect(Grouping.theme.groups([item("a"), item("b", theme: "web")]).map(\.title) == ["web", "Sem tema"])
}

@Test func columnFiltersIncludeExcludeAndToolContains() {
    var a = item("a", origin: "o/r"); a.tools = ["claude-code", "codex"]
    let b = item("b", health: .warn)
    #expect(ColumnFilter(column: .origin, value: "npx skills · o/r", exclude: false).matches(a))
    #expect(!ColumnFilter(column: .origin, value: "npx skills · o/r", exclude: false).matches(b))
    #expect(ColumnFilter(column: .tool, value: "codex", exclude: false).matches(a))
    #expect(!ColumnFilter(column: .tool, value: "codex", exclude: true).matches(a))
    #expect(ColumnFilter(column: .health, value: "Saudável", exclude: true).matches(b))
}

@Test func savedViewsRoundTripReplaceAndRefuseCorruptJSON() async throws {
    let db = try Database(path: ":memory:")
    var c = CatalogCriteria(); c.healths = [.bad]; c.origin = .npx; c.kinds = [.pure]; c.tools = ["codex"]
    let v = SavedView(name: "Problemas npx", filter: .tool("codex"), criteria: c, query: "git", grouping: .origin)
    try await db.saveView(v)
    try await db.saveView(SavedView(name: "Problemas npx", filter: .all, criteria: c, query: "", grouping: .none))   // mesmo nome substitui
    let back = try await db.savedViews()
    #expect(back.count == 1 && back[0].filter == .all && back[0].criteria == c)
    try await db.set("saved_views", "{quebrado")
    await #expect(throws: (any Error).self) { try await db.savedViews() }
}
