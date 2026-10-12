import Foundation

/// Acoes da UI sobre links: PLANEJAR (le o disco, nada muda) -> usuario aprova -> APLICAR (revalida cada passo) -> DESFAZER.
/// So symlinks (`LinkOps`): pasta real nunca e tocada. Cada aplicacao entra no diario duravel (`recovery_history`), que sobrevive a um crash.
public extension Database {
    static func exposure(_ r: Row) -> Exposure? {
        guard let p = r["path"]?.string, let d = r["skill_dir"]?.string, let t = r["tool"]?.string, let m = r["mode"]?.string else { return nil }
        var e = Exposure(path: p, skillDir: d, tool: t, scope: r["scope"]?.string ?? "global", projectRoot: r["project_root"]?.string, mode: m, realPath: r["real_path"]?.string)
        e.kind = SkillKind(rawValue: r["kind"]?.string ?? "pure") ?? .pure
        e.targetDir = r["target_dir"]?.string ?? d
        return e
    }

    /// Raizes onde o app tem permissao de mexer em links: catalogo + plugins + o que o usuario aprovou. Nunca varre o HOME.
    func allowedRoots(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> [Root] { StandardRoots.all(home: home, lock: lock, approved: try approvedRoots()) }

    /// Exposicoes de UM item (mesma pasta e mesmo tipo), UMA por caminho: ferramentas que compartilham a mesma pasta geram varias
    /// exposicoes para o MESMO link, e planejar o mesmo `unlink` duas vezes faria o segundo passo ser recusado por "mudou".
    func exposures(of item: CatalogItem) throws -> [Exposure] {
        Self.uniqueByPath(try exposures(of: item.dir).compactMap(Self.exposure).filter { $0.kind == item.kind })
    }

    static func uniqueByPath(_ e: [Exposure]) -> [Exposure] {
        var seen = Set<String>()
        return e.filter { seen.insert($0.path).inserted }
    }

    /// Remover os links das ferramentas que a enxergam fora da regra "so estas ferramentas". Ferramenta que le o deposito direto
    /// volta como `readsDepotDirectly` (nao existe link dela: a unica saida e tirar a skill do deposito).
    func planRemoveMisplaced(_ item: CatalogItem, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkPlan {
        let bad = Set(item.misplacedTools)
        let all = try exposures(of: item.dir).compactMap(Self.exposure).filter { $0.kind == item.kind }
        // Um link e UM caminho, mesmo que varias ferramentas o leiam: se uma ferramenta PERMITIDA usa o mesmo caminho, remover tiraria
        // a skill dela tambem. Esse caso nao e removivel por aqui (`sharedWithAllowedTool`).
        let allowedPaths = Set(all.filter { !bad.contains($0.tool) && $0.tool != "agents" }.map(\.path))   // "agents" = armazenamento, nao harness
        let misplaced = all.filter { bad.contains($0.tool) }
        var plan = LinkOps.planRemove(Self.uniqueByPath(misplaced.filter { !allowedPaths.contains($0.path) }), depot: lock.skillsDir, allowed: try allowedRoots(lock: lock, home: home))
        for e in Self.uniqueByPath(misplaced.filter { allowedPaths.contains($0.path) }) { plan.refused.append(.init(path: e.path, why: .sharedWithAllowedTool)) }
        return plan
    }

    /// Link quebrado -> reapontar para a pasta de mesmo nome no deposito (so se ela existe).
    func planRepairLinks(_ item: CatalogItem, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkPlan {
        LinkOps.planRepairBroken(try exposures(of: item).filter { $0.realPath == nil }, depot: lock.skillsDir, allowed: try allowedRoots(lock: lock, home: home))
    }

    /// Link quebrado -> remover o link (decisao do usuario; o conteudo ja nao existia).
    func planRemoveBrokenLinks(_ item: CatalogItem, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkPlan {
        LinkOps.planRemove(try exposures(of: item).filter { $0.realPath == nil && $0.mode == "symlink" }, depot: lock.skillsDir, allowed: try allowedRoots(lock: lock, home: home))
    }

    /// Aplica (revalidando) e registra o que de fato mudou. Nada aplicado = nada registrado.
    @discardableResult
    func applyLinks(_ plan: LinkPlan, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkOps.Result {
        let res = LinkOps.apply(plan, allowed: try allowedRoots(lock: lock, home: home), depot: lock.skillsDir)
        try recordLinkResult(res.applied)
        return res
    }

    /// Quantos passos o "desfazer" desfaria (a ultima leva: passos gravados no mesmo instante).
    func lastLinkBatch() throws -> [(id: Int64, step: LinkStep)] {
        let rows = try query("SELECT id, ts FROM recovery_history WHERE kind LIKE 'link-%' AND result='applied' ORDER BY id DESC")
        guard let ts = rows.first?["ts"]?.string else { return [] }
        let ids = Set(rows.filter { $0["ts"]?.string == ts }.compactMap { $0["id"]?.int })
        return try undoableLinkSteps().filter { ids.contains($0.id) }
    }

    @discardableResult
    func undoLastLinkBatch(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkOps.Result {
        let batch = try lastLinkBatch()
        guard !batch.isEmpty else { return LinkOps.Result() }
        let res = LinkOps.undo(batch.map(\.step), allowed: try allowedRoots(lock: lock, home: home), depot: lock.skillsDir)
        // So marca como desfeito o que realmente voltou; o que foi recusado continua desfazivel.
        let undonePaths = Set(res.applied.map(\.path))
        try markLinkSteps(batch.filter { undonePaths.contains($0.step.path) }.map(\.id), result: "undone")
        return res
    }
}
