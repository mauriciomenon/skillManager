import Foundation

/// Uma skill como o USUARIO a ve: varias linhas `skill` (uma por caminho/ferramenta) que levam ao MESMO conteudo viram um item so
/// (dedupe por caminho real, invariante 5). Cada caminho continua em `exposures`. Link quebrado nao tem caminho real: fica sozinho.
public struct CatalogItem: Identifiable, Hashable, Sendable {
    public enum Health: Int, Comparable, Sendable { case ok = 0, warn = 1, bad = 2
        public static func < (a: Health, b: Health) -> Bool { a.rawValue < b.rawValue }
        public var label: String { switch self { case .ok: "Saudável"; case .warn: "Atenção"; case .bad: "Problema" } }
    }
    public var id: String { key }
    public internal(set) var key: String               // caminho real (ou o proprio caminho se o link esta quebrado)
    public let name: String
    public let kind: SkillKind
    public internal(set) var origin: String?           // owner/repo do lock
    public internal(set) var originInherited: Bool     // veio do nome da pasta, nao do deposito canonico
    public internal(set) var verified: Bool            // conteudo local == hash do lock
    public internal(set) var theme: String?
    public let description: String
    public internal(set) var health: Health
    public internal(set) var tools: [String]           // ferramentas/raizes onde aparece (inclui "agents" = deposito)
    public internal(set) var copies: Int               // quantos caminhos levam a ele
    public let broken: Bool              // sem caminho real
    public let restrictedTo: [String]?   // regra "so estas ferramentas" (skill_compat)

    /// Plugin dono da skill, lido do caminho (`.../<plugin>[/<versao|sha>]/skills/<skill>`): distingue "access" de plugins diferentes.
    public var container: String? { if let c = cachedContainer { return c }; return computeContainer() }
    /// Caches preenchidos pelo catalogo (`cachePathFacts`): `container`/`bundledIn` eram recalculados (caminho + regex) a cada
    /// filtro/ordenacao e apareciam no topo do `sample`. Itens montados a mao (testes) caem no calculo.
    var cachedContainer: String??, cachedBundledIn: String??
    mutating func cachePathFacts() { cachedContainer = .some(computeContainer()); cachedBundledIn = .some(computeBundledIn()) }
    func computeContainer() -> String? {
        guard kind == .plugin else { return nil }
        let c = URL(fileURLWithPath: key).pathComponents
        guard let i = c.lastIndex(of: "skills"), i > 0 else { return nil }
        var j = i - 1
        if j > 0, c[j].range(of: #"^(v?\d[\w.+-]*|[0-9a-f]{7,40})$"#, options: .regularExpression) != nil { j -= 1 }   // pasta de versao/sha
        // Plugins sincronizados vivem em pastas UUID (`<uuid>_<uuid>/<uuid>~g2`): o nome nao esta no caminho, so um rotulo curto e estavel.
        if c[j].range(of: #"^[0-9a-f]{8}-[0-9a-f-]{4,}"#, options: .regularExpression) != nil { return "sincronizado \(c[j].prefix(8))" }
        return c[j]
    }
    /// Caminhos reais de TODAS as copias agrupadas neste item (a mesma skill replicada em varias ferramentas = UM item). Vazio = so `key`.
    public internal(set) var memberKeys: [String] = []
    public var keys: [String] { memberKeys.isEmpty ? [key] : memberKeys }
    /// Das `keys`, as copias que o CODEX enxerga (tem exposicao `codex*`). Desligar/marcar no Codex vale so para elas: uma copia que
    /// so o Claude ve nunca entra no config.toml nem impede o item de contar como desligado. Vazio (itens montados a mao) = `keys`.
    public internal(set) var codexKeys: [String] = []
    public var codexCopies: [String] { codexKeys.isEmpty ? keys : codexKeys }
    /// Quantas COPIAS reais (pastas distintas) existem; `copies` conta caminhos/atalhos.
    public var realCopies: Int { keys.count }

    /// Junta outra copia IDENTICA (mesmo nome, tipo e conteudo) neste item. A representante preferida e a da pasta global.
    mutating func absorb(_ o: CatalogItem) {
        let wasDepot = inDepot
        memberKeys = keys + o.keys
        codexKeys += o.codexKeys
        tools = Set(tools).union(o.tools).sorted()
        projects = Set(projects).union(o.projects).sorted()
        excludedTools = Set(excludedTools).union(o.excludedTools).sorted()
        copies += o.copies
        if o.health > health { health = o.health; topIssue = o.topIssue }
        issueCount += o.issueCount
        // representante = a da pasta global: origem e verificacao vem DELA (senao uma copia lida antes tira o "Atualizar")
        if !wasDepot && o.inDepot { key = o.key; origin = o.origin; originInherited = o.originInherited; verified = o.verified }
    }

    /// Codigo do aviso MAIS GRAVE desta skill (para a coluna "Estado" dizer o que e, em vez de so uma cor) e quantos avisos ha.
    public internal(set) var topIssue: String? = nil
    public internal(set) var issueCount = 0
    public var healthTitle: String { topIssue.map { IssueGuide.guide($0).title } ?? health.label }
    /// Para ordenar a tabela por numero de ferramentas.
    public var harnessCount: Int { harnesses.count }

    /// Hash do conteudo (tree SHA local): permite descobrir que uma skill "solta" e copia de uma skill de plugin.
    public internal(set) var contentHash: String? = nil
    public internal(set) var copyOfPlugin: String? = nil

    /// DE ONDE a skill vem, na melhor evidencia disponivel (nao so "tem ou nao entrada no lock").
    public enum Provenance: Equatable, Sendable {
        case npx(String)            // entrada no lock do npx skills (owner/repo)
        case plugin(String)         // vive dentro de um plugin da ferramenta
        case copyOfPlugin(String)   // pasta solta com o MESMO conteudo de uma skill desse plugin
        case bundled(String)        // embutida na propria ferramenta (`.system`)
        case unknown                // nenhuma evidencia: instalada a mao ou por outro meio
    }
    /// `<tool>/skills/.system/<skill>`: skills que a propria ferramenta traz.
    public var bundledIn: String? { if let b = cachedBundledIn { return b }; return computeBundledIn() }
    func computeBundledIn() -> String? {
        let c = URL(fileURLWithPath: key).pathComponents
        guard let i = c.firstIndex(of: ".system"), i >= 2 else { return nil }
        return c[i - 2].trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
    public var provenance: Provenance {
        if kind == .plugin { return .plugin(container ?? "?") }
        if let o = origin, !originInherited { return .npx(o) }
        if let p = copyOfPlugin { return .copyOfPlugin(p) }
        if let b = bundledIn { return .bundled(b) }
        if let o = origin { return .npx(o) }
        return .unknown
    }
    /// Texto curto e claro para a coluna "Origem".
    public var provenanceLabel: String {
        switch provenance {
        case .npx(let o): originInherited ? "npx skills · \(o) (herdada)" : "npx skills · \(o)"
        case .plugin(let p): "plugin · \(p)"
        case .copyOfPlugin(let p): "cópia do plugin \(p)"
        case .bundled(let t): "embutida em \(t)"
        case .unknown: ownFolderOf.map { "pasta própria de \($0) (fora do npx skills)" } ?? "origem desconhecida"
        }
    }
    /// Sem evidencia de instalador, mas a pasta real mora SO na raiz de UMA ferramenta (fora da pasta global): instalada a mao ou pelo
    /// marketplace dela. So rotulo: o filtro "origem desconhecida" continua contando (nao ha prova de quem instalou).
    public var ownFolderOf: String? {
        guard !broken, !inDepot, kind == .pure, harnesses.count == 1 else { return nil }
        return harnesses[0]
    }
    /// Nome da pasta da skill (identidade estavel; chave de `skill_compat` e de `exposure`).
    public var dir: String = ""
    /// Projetos (pasta raiz aprovada) onde a skill aparece em `<proj>/.<tool>/skills`. Vazio = so global.
    public internal(set) var projects: [String] = []
    /// Marcada como favorita pelo usuario (tabela `skill_favorite`, por pasta + tipo).
    public internal(set) var favorite = false
    /// Protegida pelo usuario (tabela `skill_protected`): nenhuma acao a tira de ferramenta nem a desinstala.
    public internal(set) var isProtected = false
    /// Ferramentas de onde o usuario TIROU a skill (tabela `tool_exclusion`).
    public internal(set) var excludedTools: [String] = []
    /// Tirada pelo usuario e de volta (tipicamente por um `skills update`, que reinstala em todas as ferramentas detectadas).
    public var reappearedTools: [String] { harnesses.filter(excludedTools.contains) }
    /// Ferramentas que a enxergam FORA da lista permitida (`<tool>:system` conta como `<tool>`). Vazio = sem regra ou tudo certo.
    public var misplacedTools: [String] {
        guard let only = restrictedTo else { return [] }
        return activeHarnesses.filter { !only.contains(String($0.split(separator: ":").first ?? Substring($0))) }
    }
    public var inDepot: Bool { tools.contains("agents") }
    /// Ferramentas que de fato USAM a skill (o deposito e armazenamento, nao um harness).
    public var harnesses: [String] { tools.filter { $0 != "agents" } }
    /// Ferramentas que enxergam a skill mas a DESLIGAM na propria config (Claude `skillOverrides`, Codex `enabled = false`).
    /// Preenchido por `ToolConfig.applyingConfigOff`.
    public internal(set) var configOff: Set<String> = []
    /// Ferramentas que de fato a CARREGAM (enxergam e nao desligaram na config).
    public var activeHarnesses: [String] { harnesses.filter { !configOff.contains($0) } }
}

/// Filtros da barra lateral. Predicado puro (testavel), sem UI.
public enum CatalogFilter: Hashable, Sendable, Codable {
    case all, problems, broken, plugins, noOrigin, verified, restricted, misplaced, favorites, reappeared
    case tool(String), theme(String), project(String)

    public func matches(_ i: CatalogItem) -> Bool {
        switch self {
        case .all: true
        case .problems: i.health != .ok
        case .broken: i.broken
        case .plugins: i.kind == .plugin
        case .noOrigin: i.provenance == .unknown                 // sem NENHUMA evidencia (nem lock, nem plugin, nem embutida)
        case .verified: i.verified
        case .restricted: i.restrictedTo != nil
        case .misplaced: !i.misplacedTools.isEmpty
        case .tool(let t): i.tools.contains(t)
        case .theme(let t): i.theme == t
        case .project(let p): i.projects.contains(p)
        case .favorites: i.favorite
        case .reappeared: !i.reappearedTools.isEmpty
        }
    }
}

public struct CatalogDetail: Sendable {
    public let issues: [(code: String, severity: String, detail: String)]
    public let exposures: [Database.Row]
}

public extension Database {
    /// Catalogo + numero da leitura. O actor roda uma coisa por vez, entao leitura de numero maior viu toda escrita anterior: quem
    /// publica a lista descarta leitura mais velha que a ja publicada (rescan lento nao apaga um tema gravado no meio dele).
    func stampedCatalog() throws -> (seq: Int, items: [CatalogItem]) {
        catalogSeq += 1
        let seq = catalogSeq
        return (seq, try catalog())
    }

    func catalog() throws -> [CatalogItem] {
        let compat: [String: [String]] = Dictionary(uniqueKeysWithValues: try query("SELECT skill_name, kind, tools FROM skill_compat").compactMap { r in
            guard let n = r["skill_name"]?.string, let k = r["kind"]?.string, let t = r["tools"]?.string else { return nil }
            return ("\(k)/\(n)", t.split(separator: ",").map(String.init))
        })
        // Ferramentas e caminhos vem das EXPOSICOES (o inventario ja deduplicou por caminho real; cada caminho fica em `exposure`).
        var expTools: [String: Set<String>] = [:], expPaths: [String: Set<String>] = [:]
        for e in try query("SELECT path, tool, kind, real_path FROM exposure WHERE real_path IS NOT NULL") {
            guard let rp = e["real_path"]?.string, let t = e["tool"]?.string, let p = e["path"]?.string else { continue }
            let k = "\(e["kind"]?.string ?? "pure")|\(rp)"
            expTools[k, default: []].insert(t); expPaths[k, default: []].insert(p)
        }
        var expProjects: [String: Set<String>] = [:]
        for e in try query("SELECT kind, real_path, project_root FROM exposure WHERE real_path IS NOT NULL AND project_root IS NOT NULL") {
            guard let rp = e["real_path"]?.string, let pr = e["project_root"]?.string else { continue }
            expProjects["\(e["kind"]?.string ?? "pure")|\(rp)", default: []].insert(pr)
        }
        let rows = try query("""
            SELECT COALESCE(real_path, path) AS key, MIN(name) AS name, kind, MAX(origin) AS origin, MAX(origin_inherited) AS inh, MAX(verified) AS ver,
                   MAX(theme) AS theme, MAX(local_hash) AS lh, MAX(description) AS description, MAX(CASE health WHEN 'bad' THEN 2 WHEN 'warn' THEN 1 ELSE 0 END) AS h,
                   group_concat(DISTINCT tool) AS tools, COUNT(*) AS copies, MAX(real_path IS NULL) AS broken, MIN(path) AS path
            FROM skill GROUP BY key, kind ORDER BY name COLLATE NOCASE
            """)
        let lockOrigins = try knownProvenance().origins
        // Tema vem de `skill_theme` (a fonte), nao da coluna copiada no scan: mudar o tema de varias skills reflete na hora, sem rescan.
        let favs = Set(try query("SELECT dir_name, kind FROM skill_favorite").compactMap { r in
            r["dir_name"]?.string.map { "\(r["kind"]?.string ?? "pure")/\($0)" }
        })
        let prot = try protectedDirs()
        var excl: [String: Set<String>] = [:]
        for r in try query("SELECT dir_name, kind, tool FROM tool_exclusion") {
            if let d = r["dir_name"]?.string, let t = r["tool"]?.string { excl["\(r["kind"]?.string ?? "pure")/\(d)", default: []].insert(t) }
        }
        var themes: [String: String] = [:]
        for t in try query("SELECT dir_name, kind, theme FROM skill_theme") {
            if let d = t["dir_name"]?.string, let k = t["kind"]?.string, let th = t["theme"]?.string { themes["\(k)/\(d)"] = th }
        }
        let built: [CatalogItem] = rows.compactMap { r in
            guard let key = r["key"]?.string, let name = r["name"]?.string else { return nil }
            let kind = SkillKind(rawValue: r["kind"]?.string ?? "pure") ?? .pure
            let tools = Set((r["tools"]?.string ?? "").split(separator: ",").map(String.init)).union(expTools["\(kind.rawValue)|\(key)"] ?? [])
            let dir = URL(fileURLWithPath: r["path"]?.string ?? key).lastPathComponent
            // Skill perdida: a origem vem da EVIDENCIA do lock (o lock ainda a conhece; e o que permite reinstalar/restaurar).
            let origin = r["origin"]?.string ?? (r["broken"]?.int == 1 && kind == .pure ? lockOrigins[dir] : nil)
            var item = CatalogItem(key: key, name: name, kind: kind, origin: origin, originInherited: r["inh"]?.int == 1,
                               verified: r["ver"]?.int == 1, theme: r["theme"]?.string, description: r["description"]?.string ?? "",
                               health: CatalogItem.Health(rawValue: Int(r["h"]?.int ?? 0)) ?? .ok,
                               tools: tools.sorted(),
                               copies: max(Int(r["copies"]?.int ?? 1), expPaths["\(kind.rawValue)|\(key)"]?.count ?? 0), broken: r["broken"]?.int == 1,
                               restrictedTo: compat["\(kind.rawValue)/\(dir)"])
            item.dir = dir
            if tools.contains(where: { $0.hasPrefix("codex") }) { item.codexKeys = [key] }   // antes de juntar copias: por caminho
            item.projects = (expProjects["\(kind.rawValue)|\(key)"] ?? []).sorted()
            item.favorite = favs.contains("\(kind.rawValue)/\(dir)")
            item.excludedTools = excl["\(kind.rawValue)/\(dir)"]?.sorted() ?? []
            item.isProtected = prot.contains(dir)
            item.theme = themes["\(kind.rawValue)/\(dir)"]
            item.contentHash = r["lh"]?.string
            return item
        }
        // "Solta" so na aparencia: pasta pura com o MESMO conteudo de uma skill de plugin veio desse plugin (copiada/sincronizada).
        var pluginByHash: [String: String] = [:]
        for it in built where it.kind == .plugin && !it.broken { if let h = it.contentHash, let c = it.container, pluginByHash[h] == nil { pluginByHash[h] = c } }
        // Aviso mais grave por skill (bad antes de warn; empate = codigo em ordem), para a coluna "Estado" dizer O QUE e.
        var worst: [String: (code: String, rank: Int, count: Int)] = [:]
        for r in try query("SELECT COALESCE(s.real_path, s.path) AS k, s.kind AS kind, i.code AS code, i.severity AS sev FROM issue i JOIN skill s ON s.id = i.skill_id") {
            guard let k = r["k"]?.string, let kd = r["kind"]?.string, let code = r["code"]?.string else { continue }
            let key = "\(kd)|\(k)", rank = r["sev"]?.string == "bad" ? 0 : 1
            if let w = worst[key] { worst[key] = (rank, code) < (w.rank, w.code) ? (code, rank, w.count + 1) : (w.code, w.rank, w.count + 1) } else { worst[key] = (code, rank, 1) }
        }
        let built2: [CatalogItem] = built.map { it in
            var c = it
            if let w = worst["\(it.kind.rawValue)|\(it.key)"] { c.topIssue = w.code; c.issueCount = w.count }
            if it.broken { c.topIssue = "BROKEN_LINK"; c.issueCount = max(c.issueCount, 1) }
            if it.kind == .pure, it.origin == nil, let h = it.contentHash, let p = pluginByHash[h] { c.copyOfPlugin = p }
            return c
        }
        // Skill PERDIDA = um item so, nao um por ferramenta: o mesmo nome com links quebrados em 56 ferramentas e UMA skill sumida
        // (e a acao -- restaurar, reapontar, remover -- vale para todos os links dela).
        // A MESMA skill replicada em varias ferramentas (copias reais de conteudo identico, caminhos diferentes) e UM item: antes
        // `qt-cmake-project` aparecia 70 vezes. Agrupa por (tipo, pasta, hash do conteudo, plugin dono); conteudo diferente = outro item.
        var grouped: [CatalogItem] = [], gAt: [String: Int] = [:]
        for it in built2 {
            guard !it.broken, let h = it.contentHash else { grouped.append(it); continue }
            let gk = "\(it.kind.rawValue)|\(it.dir)|\(h)|\(it.container ?? "")"
            if let i = gAt[gk] { grouped[i].absorb(it) } else { gAt[gk] = grouped.count; grouped.append(it) }
        }
        var out: [CatalogItem] = [], at: [String: Int] = [:]
        for it in grouped {
            guard it.broken else { out.append(it); continue }
            let k = "broken:\(it.kind.rawValue):\(it.dir)"
            if let i = at[k] {
                out[i].tools = Set(out[i].tools).union(it.tools).sorted(); out[i].copies += it.copies; out[i].health = max(out[i].health, it.health)
            } else { var first = it; first.key = k; at[k] = out.count; out.append(first) }
        }
        // `key` nao muda mais daqui em diante: agora sim guardar o que se deduz do caminho (filtros/ordenacao leem toda hora)
        return out.map { var i = $0; i.cachePathFacts(); return i }
    }

    /// Problemas e exposicoes de UM item (sob demanda, quando o usuario o seleciona).
    func detail(of item: CatalogItem) throws -> CatalogDetail {
        // Item de skill perdida agrupa varios caminhos quebrados (mesma pasta): seleciona por pasta; senao, pelo caminho real.
        let ids: [Int64] = item.broken
            ? try query("SELECT id, path FROM skill WHERE real_path IS NULL AND kind = ?", [.text(item.kind.rawValue)])
                .filter { $0["path"]?.string.map { URL(fileURLWithPath: $0).lastPathComponent } == item.dir }.compactMap { $0["id"]?.int }
            : try item.keys.flatMap { k in try query("SELECT id FROM skill WHERE COALESCE(real_path, path) = ? AND kind = ?", [.text(k), .text(item.kind.rawValue)]).compactMap { $0["id"]?.int } }
        var seenCode = Set<String>(), issues: [(code: String, severity: String, detail: String)] = []
        for id in ids {
            for r in try query("SELECT code, severity, detail FROM issue WHERE skill_id = ? ORDER BY CASE severity WHEN 'bad' THEN 0 ELSE 1 END, code", [.int(id)]) {
                let code = r["code"]?.string ?? "?"
                guard seenCode.insert(code).inserted else { continue }     // o mesmo problema em 56 caminhos aparece uma vez
                issues.append((code, r["severity"]?.string ?? "warn", r["detail"]?.string ?? ""))
            }
        }
        // So os caminhos DESTE item (mesma regra das acoes, `rawExposures`): pelo nome da pasta apenas, "access" do plugin discord
        // mostrava tambem os caminhos do "access" do imessage e do telegram.
        let keys = Set(item.keys)
        var seen = Set<String>(), exp: [Row] = []
        for e in try exposures(of: item.dir) where (e["kind"]?.string ?? "pure") == item.kind.rawValue {
            let rp = e["real_path"]?.string
            guard item.broken ? rp == nil : rp.map(keys.contains) == true else { continue }
            if seen.insert("\(e["path"]?.string ?? "")|\(e["tool"]?.string ?? "")").inserted { exp.append(e) }
        }
        return CatalogDetail(issues: issues, exposures: exp)
    }
}
