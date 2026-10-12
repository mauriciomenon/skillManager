import Foundation
import Testing
@testable import SkillCore

private func item(_ name: String, kind: SkillKind = .pure, origin: String? = nil, health: CatalogItem.Health = .ok, tools: [String] = []) -> CatalogItem {
    CatalogItem(key: "/k/\(name)", name: name, kind: kind, origin: origin, originInherited: false, verified: false, theme: nil, description: "",
                health: health, tools: tools, copies: 1, broken: false, restrictedTo: nil)
}

/// Filtros: grupos somam (E), dentro do grupo vale "qualquer um"; "sem ferramenta" acha o que nenhum harness usa.
@Test func criteriaCombineGroupsAndFindSkillsNoToolUses() {
    let a = item("a", origin: "o/a", tools: ["agents", "claude-code"]), b = item("b", kind: .plugin, health: .bad, tools: ["codex"]), c = item("c", tools: ["agents"])
    var f = CatalogCriteria()
    #expect(!f.isActive && [a, b, c].allSatisfy(f.matches))
    f.tools = ["claude-code", "codex"]; #expect([a, b, c].filter(f.matches).map(\.name) == ["a", "b"])        // OU dentro do grupo
    f.healths = [.bad]; #expect([a, b, c].filter(f.matches).map(\.name) == ["b"])                             // E entre grupos
    f = CatalogCriteria(); f.noTool = true; #expect([a, b, c].filter(f.matches).map(\.name) == ["c"])
    f = CatalogCriteria(); f.origin = .without; f.kinds = [.pure]; #expect([a, b, c].filter(f.matches).map(\.name) == ["c"] && f.activeCount == 2)
}

/// O app propoe sozinho o que conserta (restaurar verificada, reapontar, remover orfaos) e aplica em lote, sem tocar em pasta real.
@Test func suggestionsFindWhatCanBeFixedAndBulkActionsApplyIt() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-bulk-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lock = LockFile(url: home.appendingPathComponent(".agents/.skill-lock.json"), skillsDir: depot)
    func folder(_ root: URL, _ n: String, extra: String = "") throws {
        let d = root.appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n\(extra)".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let aug = home.appendingPathComponent(".augment/skills"), bob = home.appendingPathComponent(".bob/skills")
    try fm.createDirectory(at: aug, withIntermediateDirectories: true)
    try folder(depot, "fixme"); try folder(bob, "lost", extra: "conteudo")
    func broken(_ n: String) throws { try fm.createSymbolicLink(at: aug.appendingPathComponent(n), withDestinationURL: home.appendingPathComponent("nada")) }
    try broken("fixme"); try broken("lost"); try broken("orphan")
    let h = try #require(try GitTree.sha(of: bob.appendingPathComponent("lost")))

    let r = SkillScanner.inspect(StandardRoots.all(home: home, lock: lock))
    let db = try Database(path: ":memory:")
    let snap = LockFile.Snapshot(version: 3, entries: ["lost": #"{"source":"o/lost","skillFolderHash":"\#(h)"}"#])
    try await db.ingest(r.infos, origins: ["lost": "o/lost"], hashes: ["lost": h], lock: snap, exposures: r.exposures)

    let s = try await db.suggestions(lock: lock, home: home)
    #expect(s.map(\.kind) == [.restoreVerified, .repairLinks, .removeDeadLinks])
    #expect(s.first { $0.kind == .removeDeadLinks }?.items.map(\.dir) == ["orphan"] && s.first { $0.kind == .repairLinks }?.items.map(\.dir) == ["fixme"])

    // reapontar: o link de `fixme` volta a resolver para o deposito; a pasta real do deposito nao muda
    let repair = try #require(s.first { $0.kind == .repairLinks })
    let rp = try await db.bulkPlan(.repairLinks, items: repair.items, lock: lock, home: home)
    let appliedRepair = try await db.applyLinks(rp, lock: lock, home: home)
    #expect(rp.steps.count == 1 && appliedRepair.applied.count == 1)
    #expect(fm.fileExists(atPath: aug.appendingPathComponent("fixme/SKILL.md").path))
    // orfaos: so o link some
    let dead = try #require(s.first { $0.kind == .removeDeadLinks })
    let deadPlan = try await db.bulkPlan(.removeDeadLinks, items: dead.items, lock: lock, home: home)
    let appliedDead = try await db.applyLinks(deadPlan, lock: lock, home: home)
    #expect(appliedDead.applied.count == 1)
    #expect((try? fm.destinationOfSymbolicLink(atPath: aug.appendingPathComponent("orphan").path)) == nil)
    // restaurar: copia verificada entra no deposito (hash confere); nunca sobrescreve
    let toRestore = try #require(s.first { $0.kind == .restoreVerified }).items
    let res = try await db.restoreVerified(toRestore, lock: lock)
    let restoredHash = try GitTree.sha(of: depot.appendingPathComponent("lost"))
    #expect(res.restored == ["lost"] && restoredHash == h)
}
