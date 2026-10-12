import Foundation

/// Uma skill como o USUARIO a ve: varias linhas `skill` (uma por caminho/ferramenta) que levam ao MESMO conteudo viram um item so
/// (dedupe por caminho real, invariante 5). Cada caminho continua em `exposures`. Link quebrado nao tem caminho real: fica sozinho.
public struct CatalogItem: Identifiable, Hashable, Sendable {
    public enum Health: Int, Comparable, Sendable { case ok = 0, warn = 1, bad = 2
        public static func < (a: Health, b: Health) -> Bool { a.rawValue < b.rawValue }
        public var label: String { switch self { case .ok: "Saudável"; case .warn: "Atenção"; case .bad: "Problema" } }
    }
    public var id: String { key }
    public let key: String               // caminho real (ou o proprio caminho se o link esta quebrado)
    public let name: String
    public let kind: SkillKind
    public let origin: String?           // owner/repo do lock
    public let originInherited: Bool     // veio do nome da pasta, nao do deposito canonico
    public let verified: Bool            // conteudo local == hash do lock
    public let theme: String?
    public let description: String
    public let health: Health
    public let tools: [String]           // ferramentas/raizes onde aparece (inclui "agents" = deposito)
    public let copies: Int               // quantos caminhos levam a ele
    public let broken: Bool              // sem caminho real
    public let restrictedTo: [String]?   // regra "so estas ferramentas" (skill_compat)

    /// Plugin dono da skill, lido do caminho (`.../<plugin>[/<versao|sha>]/skills/<skill>`): distingue "access" de plugins diferentes.
    public var container: String? {
        guard kind == .plugin else { return nil }
        let c = URL(fileURLWithPath: key).pathComponents
        guard let i = c.lastIndex(of: "skills"), i > 0 else { return nil }
        var j = i - 1
        if j > 0, c[j].range(of: #"^(v?\d[\w.+-]*|[0-9a-f]{7,40})$"#, options: .regularExpression) != nil { j -= 1 }   // pasta de versao/sha
        // Plugins sincronizados vivem em pastas UUID (`<uuid>_<uuid>/<uuid>~g2`): o nome nao esta no caminho, so um rotulo curto e estavel.
        if c[j].range(of: #"^[0-9a-f]{8}-[0-9a-f-]{4,}"#, options: .regularExpression) != nil { return "sincronizado \(c[j].prefix(8))" }
        return c[j]
    }
    /// Nome da pasta da skill (identidade estavel; chave de `skill_compat` e de `exposure`).
    public var dir: String = ""
    /// Ferramentas que a enxergam FORA da lista permitida (`<tool>:system` conta como `<tool>`). Vazio = sem regra ou tudo certo.
    public var misplacedTools: [String] {
        guard let only = restrictedTo else { return [] }
        return harnesses.filter { !only.contains(String($0.split(separator: ":").first ?? Substring($0))) }
    }
    public var inDepot: Bool { tools.contains("agents") }
    /// Ferramentas que de fato USAM a skill (o deposito e armazenamento, nao um harness).
    public var harnesses: [String] { tools.filter { $0 != "agents" } }
}

/// Filtros da barra lateral. Predicado puro (testavel), sem UI.
public enum CatalogFilter: Hashable, Sendable {
    case all, problems, broken, plugins, noOrigin, verified, restricted, misplaced
    case tool(String), theme(String)

    public func matches(_ i: CatalogItem) -> Bool {
        switch self {
        case .all: true
        case .problems: i.health != .ok
        case .broken: i.broken
        case .plugins: i.kind == .plugin
        case .noOrigin: i.kind == .pure && i.origin == nil
        case .verified: i.verified
        case .restricted: i.restrictedTo != nil
        case .misplaced: !i.misplacedTools.isEmpty
        case .tool(let t): i.tools.contains(t)
        case .theme(let t): i.theme == t
        }
    }
}

public struct CatalogDetail: Sendable {
    public let issues: [(code: String, severity: String, detail: String)]
    public let exposures: [Database.Row]
}

public extension Database {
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
        let rows = try query("""
            SELECT COALESCE(real_path, path) AS key, MIN(name) AS name, kind, MAX(origin) AS origin, MAX(origin_inherited) AS inh, MAX(verified) AS ver,
                   MAX(theme) AS theme, MAX(description) AS description, MAX(CASE health WHEN 'bad' THEN 2 WHEN 'warn' THEN 1 ELSE 0 END) AS h,
                   group_concat(DISTINCT tool) AS tools, COUNT(*) AS copies, MAX(real_path IS NULL) AS broken, MIN(path) AS path
            FROM skill GROUP BY key, kind ORDER BY name COLLATE NOCASE
            """)
        return rows.compactMap { r in
            guard let key = r["key"]?.string, let name = r["name"]?.string else { return nil }
            let kind = SkillKind(rawValue: r["kind"]?.string ?? "pure") ?? .pure
            let tools = Set((r["tools"]?.string ?? "").split(separator: ",").map(String.init)).union(expTools["\(kind.rawValue)|\(key)"] ?? [])
            let dir = URL(fileURLWithPath: r["path"]?.string ?? key).lastPathComponent
            var item = CatalogItem(key: key, name: name, kind: kind, origin: r["origin"]?.string, originInherited: r["inh"]?.int == 1,
                               verified: r["ver"]?.int == 1, theme: r["theme"]?.string, description: r["description"]?.string ?? "",
                               health: CatalogItem.Health(rawValue: Int(r["h"]?.int ?? 0)) ?? .ok,
                               tools: tools.sorted(),
                               copies: max(Int(r["copies"]?.int ?? 1), expPaths["\(kind.rawValue)|\(key)"]?.count ?? 0), broken: r["broken"]?.int == 1,
                               restrictedTo: compat["\(kind.rawValue)/\(dir)"])
            item.dir = dir
            return item
        }
    }

    /// Problemas e exposicoes de UM item (sob demanda, quando o usuario o seleciona).
    func detail(of item: CatalogItem) throws -> CatalogDetail {
        let issues = try query("""
            SELECT i.code, i.severity, i.detail FROM issue i JOIN skill s ON s.id = i.skill_id
            WHERE COALESCE(s.real_path, s.path) = ? AND s.kind = ? ORDER BY CASE i.severity WHEN 'bad' THEN 0 ELSE 1 END, i.code
            """, [.text(item.key), .text(item.kind.rawValue)]).map { (code: $0["code"]?.string ?? "?", severity: $0["severity"]?.string ?? "warn", detail: $0["detail"]?.string ?? "") }
        let dirs = try query("SELECT DISTINCT path FROM skill WHERE COALESCE(real_path, path) = ? AND kind = ?", [.text(item.key), .text(item.kind.rawValue)])
            .compactMap { $0["path"]?.string.map { URL(fileURLWithPath: $0).lastPathComponent } }
        var seen = Set<String>(), exp: [Row] = []
        for d in dirs { for e in try exposures(of: d) where seen.insert("\(e["path"]?.string ?? "")|\(e["tool"]?.string ?? "")").inserted { exp.append(e) } }
        return CatalogDetail(issues: issues, exposures: exp)
    }
}
