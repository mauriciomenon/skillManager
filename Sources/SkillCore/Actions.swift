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
    func allowedRoots(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> [Root] {
        if let m = allowedRootsMemo { return m }
        return StandardRoots.all(home: home, lock: lock, approved: try usableApprovedRoots(lock: lock, home: home))
    }

    /// Roda `body` com as raizes calculadas uma vez (antes, cada item com problema refazia ~80 checagens de disco + consulta;
    /// revisao 11, P-17). So para corpo SINCRONO: o actor nao intercala outra chamada no meio.
    func withAllowedRoots<T>(lock: LockFile, home: URL, _ body: () throws -> T) throws -> T {
        guard allowedRootsMemo == nil else { return try body() }
        allowedRootsMemo = try allowedRoots(lock: lock, home: home)
        defer { allowedRootsMemo = nil }
        return try body()
    }

    /// Exposicoes de UM item (mesma pasta e mesmo tipo), UMA por caminho: ferramentas que compartilham a mesma pasta geram varias
    /// exposicoes para o MESMO link, e planejar o mesmo `unlink` duas vezes faria o segundo passo ser recusado por "mudou".
    func exposures(of item: CatalogItem) throws -> [Exposure] {
        Self.uniqueByPath(try rawExposures(of: item))
    }

    /// So as exposicoes DESTE item: o nome da pasta nao basta (skill global `foo`, `foo` de projeto e `foo` de plugin sao itens distintos).
    /// Item vivo = mesmo caminho real; item de skill perdida = links quebrados dessa pasta.
    func rawExposures(of item: CatalogItem) throws -> [Exposure] {
        let all = try exposures(of: item.dir).compactMap(Self.exposure).filter { $0.kind == item.kind }
        let keys = Set(item.keys)
        return item.broken ? all.filter { $0.realPath == nil } : all.filter { $0.realPath.map(keys.contains) == true }
    }

    /// Chave canonica de um link: pasta-pai RESOLVIDA + nome. Duas ferramentas cujos caminhos textuais diferem mas que caem no mesmo
    /// link (uma raiz que e symlink para a outra) sao o MESMO link.
    static func canonicalLinkKey(_ path: String) -> String {
        let u = URL(fileURLWithPath: path)
        return u.deletingLastPathComponent().resolvingSymlinksInPath().path + "/" + u.lastPathComponent
    }

    static func uniqueByPath(_ e: [Exposure]) -> [Exposure] {
        var seen = Set<String>()
        return e.filter { seen.insert(canonicalLinkKey($0.path)).inserted }
    }

    /// Remover os links das ferramentas que a enxergam fora da regra "so estas ferramentas". Ferramenta que le o deposito direto
    /// volta como `readsDepotDirectly` (nao existe link dela: a unica saida e tirar a skill do deposito).
    func planRemoveMisplaced(_ item: CatalogItem, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkPlan {
        try planRemoveFromTools(item, tools: Set(item.misplacedTools), lock: lock, home: home)
    }

    /// Ligar/desligar a skill por ferramenta (tela "Ferramentas desta skill"): `add` cria atalho da pasta global na raiz GLOBAL de cada
    /// ferramenta; `remove` tira so atalhos (pasta real e recusada). Ferramenta que le a pasta global direto e recusada nos dois sentidos.
    func planToolLinks(_ item: CatalogItem, add: Set<String>, remove: Set<String>, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkPlan {
        // Restrita ("so estas ferramentas"): ligar fora da lista criaria na hora o alerta "fora da regra". Recusa.
        let outside = item.restrictedTo.map { only in add.filter { !only.contains(String($0.split(separator: ":").first ?? Substring($0))) } } ?? []
        let roots = try allowedRoots(lock: lock, home: home).filter { $0.scope == "global" && $0.kind != .plugin && add.contains($0.tool) && !outside.contains($0.tool) }
        var plan = LinkOps.planExpose(skillDir: item.dir, depot: lock.skillsDir, roots: roots)
        plan.refused += outside.sorted().map { LinkRefusal(path: "\(item.dir) → \($0)", why: .outsideRestriction) }
        var seen = Set<String>()   // ferramentas que compartilham a mesma pasta geram o MESMO atalho: um passo so
        plan.steps = plan.steps.filter { seen.insert(Self.canonicalLinkKey($0.path)).inserted }
        let r = try planRemoveFromTools(item, tools: remove, lock: lock, home: home)
        plan.steps += r.steps; plan.refused += r.refused
        return plan
    }

    /// Atalhos deste item nas ferramentas `tools`. Atalho compartilhado com uma ferramenta que FICA nao e removivel por aqui.
    func planRemoveFromTools(_ item: CatalogItem, tools bad: Set<String>, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkPlan {
        guard !bad.isEmpty else { return LinkPlan() }
        if try protectedDirs().contains(item.dir) {
            var p = LinkPlan()
            for e in try rawExposures(of: item) where bad.contains(e.tool) { p.refused.append(.init(path: e.path, why: .protected)) }
            return p
        }
        let all = try rawExposures(of: item)
        // Um link e UM caminho (canonico), mesmo que varias ferramentas o leiam: se uma ferramenta PERMITIDA usa o mesmo link, remover
        // tiraria a skill dela tambem. Esse caso nao e removivel por aqui (`sharedWithAllowedTool`).
        let allowedPaths = Set(all.filter { !bad.contains($0.tool) && $0.tool != "agents" }.map { Self.canonicalLinkKey($0.path) })   // "agents" = armazenamento, nao harness
        let misplaced = all.filter { bad.contains($0.tool) }
        var plan = LinkOps.planRemove(Self.uniqueByPath(misplaced.filter { !allowedPaths.contains(Self.canonicalLinkKey($0.path)) }), depot: lock.skillsDir, allowed: try allowedRoots(lock: lock, home: home))
        for e in Self.uniqueByPath(misplaced.filter { allowedPaths.contains(Self.canonicalLinkKey($0.path)) }) { plan.refused.append(.init(path: e.path, why: .sharedWithAllowedTool)) }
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
    /// `batch`: leva de quem ja mexeu antes NA MESMA acao (a grade remove e depois liga): um desfazer volta as duas partes.
    @discardableResult
    func applyLinks(_ plan: LinkPlan, batch: String? = nil, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkOps.Result {
        let allowed = try allowedRoots(lock: lock, home: home)
        let res = LinkOps.apply(plan, allowed: allowed, depot: lock.skillsDir)
        try recordLinksOrUndo(res.applied, batch: batch ?? UUID().uuidString, allowed: allowed, depot: lock.skillsDir)   // um id por acao
        return res
    }

    /// UMA leva so (links E lixo): as linhas `applied` com o MESMO `batch` da mais nova. Linhas antigas (sem `batch`) caem no
    /// agrupamento por instante. Escolher a leva separadamente para links e lixo misturaria levas distintas.
    func lastBatchRows() throws -> [Row] {
        let rows = try query("SELECT id, ts, batch, kind, source_path, dest_path FROM recovery_history WHERE (kind LIKE 'link-%' OR kind LIKE 'trash-%') AND result='applied' ORDER BY id DESC")
        guard let first = rows.first else { return [] }
        if let b = first["batch"]?.string { return rows.filter { $0["batch"]?.string == b } }
        return rows.filter { $0["batch"]?.string == nil && $0["ts"]?.string == first["ts"]?.string }
    }

    /// Passos de link da ultima leva (vazio se a ultima leva so tem lixo).
    func lastLinkBatch() throws -> [(id: Int64, step: LinkStep)] {
        let ids = Set(try lastBatchRows().filter { ($0["kind"]?.string ?? "").hasPrefix("link-") }.compactMap { $0["id"]?.int })
        guard !ids.isEmpty else { return [] }
        return try undoableLinkSteps().filter { ids.contains($0.id) }
    }

    @discardableResult
    func undoLastLinkBatch(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkOps.Result {
        try undoLinkSteps(try lastLinkBatch(), lock: lock, home: home)
    }

    func undoLinkSteps(_ batch: [(id: Int64, step: LinkStep)], lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkOps.Result {
        guard !batch.isEmpty else { return LinkOps.Result() }
        let res = LinkOps.undo(batch.map(\.step), allowed: try allowedRoots(lock: lock, home: home), depot: lock.skillsDir)
        // So marca como desfeito o que realmente voltou; o que foi recusado continua desfazivel.
        let undonePaths = Set(res.applied.map(\.path))
        try markLinkSteps(batch.filter { undonePaths.contains($0.step.path) }.map(\.id), result: "undone")
        return res
    }
}
