import Foundation
import Testing
@testable import SkillCore

@Test func pluginContainerComesFromThePathAndSkipsVersionFolders() {
    func item(_ key: String, _ kind: SkillKind = .plugin) -> CatalogItem {
        CatalogItem(key: key, name: "access", kind: kind, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                    health: .ok, tools: [], copies: 1, broken: false, restrictedTo: nil)
    }
    #expect(item("/h/.claude/plugins/cache/mkt/superpowers/5.1.0/skills/access").container == "superpowers")
    #expect(item("/h/.claude/plugins/cache/mkt/x/7969bfd0abc/skills/access").container == "x")
    #expect(item("/h/plugins/hawkscan/skills/access").container == "hawkscan")
    #expect(item("/h/synced/4a227cf1-2b1b-41ae-a8bf-54400d126250_79/c50be65a-06e0-4d97-a04c-67f3b7d3ef5f~g2/skills/x").container == "sincronizado c50be65a")
    #expect(item("/h/.agents/skills/access", .pure).container == nil)
}

/// A UI mostra UMA linha por conteudo (symlink do harness + deposito = 1 item), com as ferramentas juntas e os filtros da lateral.
@Test func catalogDedupesByRealPathAndFiltersMatchWhatTheSidebarPromises() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("sm-cat-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let depot = dir.appendingPathComponent("agents/skills"), claude = dir.appendingPathComponent("claude/skills")
    for n in ["a", "b"] {
        let d = depot.appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    try fm.createDirectory(at: claude, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: claude.appendingPathComponent("a"), withDestinationURL: depot.appendingPathComponent("a"))
    try fm.createSymbolicLink(at: claude.appendingPathComponent("ghost"), withDestinationURL: dir.appendingPathComponent("nada"))   // link quebrado

    let other = dir.appendingPathComponent("cursor/skills"); try fm.createDirectory(at: other, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: other.appendingPathComponent("ghost"), withDestinationURL: dir.appendingPathComponent("nada"))     // a MESMA skill perdida, em outra ferramenta
    let r = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true), Root(tool: "claude-code", url: claude), Root(tool: "cursor", url: other)])
    let db = try Database(path: ":memory:")
    let snap = LockFile.Snapshot(version: 3, entries: ["a": #"{"source":"o/a"}"#, "b": #"{"source":"o/b"}"#])
    try await db.ingest(r.infos, origins: ["a": "o/a", "b": "o/b"], lock: snap, exposures: r.exposures)
    try await db.setCompat("b", tools: ["claude-code"])

    let items = try await db.catalog()
    let a = try #require(items.first { $0.name == "a" })
    #expect(a.copies == 2 && a.tools == ["agents", "claude-code"] && a.harnesses == ["claude-code"] && a.origin == "o/a" && !a.broken)
    #expect(items.filter { $0.name == "a" }.count == 1)                                            // deposito + link = um item
    let ghost = try #require(items.first { $0.broken })
    #expect(items.filter(\.broken).count == 1 && ghost.copies == 2 && Set(ghost.tools) == ["claude-code", "cursor"] && ghost.dir == "ghost")   // uma skill perdida, nao uma por ferramenta
    #expect(ghost.health == .bad && CatalogFilter.broken.matches(ghost) && CatalogFilter.problems.matches(ghost) && !CatalogFilter.problems.matches(a))
    #expect(CatalogFilter.restricted.matches(try #require(items.first { $0.name == "b" })) && !CatalogFilter.restricted.matches(a))
    #expect(CatalogFilter.tool("claude-code").matches(a) && !CatalogFilter.tool("codex").matches(a))

    let d = try await db.detail(of: ghost)
    #expect(d.issues.contains { $0.severity == "bad" } && !d.exposures.isEmpty)
}
