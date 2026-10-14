import Foundation
import Testing
@testable import SkillCore

private func item(_ key: String, kind: SkillKind = .pure, origin: String? = nil, inherited: Bool = false) -> CatalogItem {
    CatalogItem(key: key, name: "x", kind: kind, origin: origin, originInherited: inherited, verified: false, theme: nil, description: "",
                health: .ok, tools: [], copies: 1, broken: false, restrictedTo: nil)
}

/// "Local, sem origem" mentia: a skill pode vir do npx skills, de um plugin, ser copia de plugin ou vir embutida na ferramenta.
@Test func provenanceSaysWhereASkillComesFromInsteadOfJustHasLockEntryOrNot() async throws {
    #expect(item("/h/.agents/skills/a", origin: "o/a").provenance == .npx("o/a"))
    #expect(item("/h/.agents/skills/a", origin: "o/a", inherited: true).provenanceLabel.contains("herdada"))
    #expect(item("/h/.codex/skills/.system/imagegen").provenance == .bundled("codex"))
    #expect(item("/h/.agents/skills/solta").provenance == .unknown && item("/h/.agents/skills/solta").provenanceLabel == "origem desconhecida")
    // so na raiz de UMA ferramenta, fora da pasta global: rotulo diz onde mora; continua "sem origem" para o filtro
    let own = CatalogItem(key: "/h/.hermes/skills/h", name: "h", kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil,
                          description: "", health: .ok, tools: ["hermes-agent"], copies: 1, broken: false, restrictedTo: nil)
    #expect(own.provenance == .unknown && own.provenanceLabel == "pasta própria de hermes-agent (fora do npx skills)" && CatalogFilter.noOrigin.matches(own))
    let shared = CatalogItem(key: "/h/.agents/skills/s", name: "s", kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil,
                             description: "", health: .ok, tools: ["agents", "codex"], copies: 1, broken: false, restrictedTo: nil)
    #expect(shared.provenanceLabel == "origem desconhecida")                       // na pasta global: sem palpite
    var copy = item("/h/.agents/skills/c"); copy.copyOfPlugin = "superpowers"
    #expect(copy.provenance == .copyOfPlugin("superpowers") && copy.provenanceLabel == "cópia do plugin superpowers")
    #expect(item("/h/.claude/plugins/cache/m/hawkscan/1.0.0/skills/s", kind: .plugin).provenance == .plugin("hawkscan"))

    // pasta solta com o MESMO conteudo de uma skill de plugin = copia desse plugin (e some de "origem desconhecida")
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-prov-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: home.appendingPathComponent(".agents/skills"))
    for d in [".agents/skills/x", ".agents/skills/unica", ".claude/plugins/myplug/skills/x"] {
        let u = home.appendingPathComponent(d); try fm.createDirectory(at: u, withIntermediateDirectories: true)
        try Data("---\nname: \(u.lastPathComponent)\ndescription: d\n---\nmesmo conteudo\n".utf8).write(to: u.appendingPathComponent("SKILL.md"))
    }
    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock, env: [:]))
    let db = try Database(path: ":memory:")
    try await db.ingest(r.infos, origins: [:], lock: LockFile.Snapshot(version: 3, entries: [:]), exposures: r.exposures)
    let items = try await db.catalog()
    let x = try #require(items.first { $0.kind == .pure && $0.dir == "x" })
    let unica = try #require(items.first { $0.kind == .pure && $0.dir == "unica" })
    #expect(x.provenance == .copyOfPlugin("myplug"))
    #expect(unica.provenance == .unknown)
    #expect(CatalogFilter.noOrigin.matches(unica) && !CatalogFilter.noOrigin.matches(x))
    var f = CatalogCriteria(); f.origin = .plugin
    #expect(f.matches(x) && !f.matches(unica))
}

/// Cada codigo de aviso explica o que e, o efeito e o que fazer (nada de so "HEAVY_DESC" e uma cor).
@Test func everyIssueCodeHasAPlainExplanation() {
    for code in ["HEAVY_DESC", "LONG_DESC", "NO_DESCRIPTION", "BAD_NAME", "NAME_TOO_LONG", "NAME_MISMATCH", "YAML_INVALID", "BROKEN_LINK", "NO_SKILL_MD", "SKILL_MD_UNREADABLE", "CONTAINER"] {
        let g = IssueGuide.guide(code)
        #expect(g.title != code && !g.impact.isEmpty && !g.fix.isEmpty, "\(code)")
    }
    #expect(IssueGuide.guide("HEAVY_DESC").title == "Descrição longa" && IssueGuide.guide("HEAVY_DESC").impact.contains("400"))
    #expect(IssueGuide.guide("ALGO_NOVO").title == "ALGO_NOVO")                   // codigo sem cadastro nao quebra
    #expect(IssueGuide.severityText("bad").hasPrefix("Problema") && IssueGuide.severityText("warn").hasPrefix("Aviso"))
}
