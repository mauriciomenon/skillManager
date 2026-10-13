import Foundation

// Visoes da lista: agrupar por um campo e salvar combinacoes (filtro da lateral + filtros + busca + agrupamento) com um nome.
// Ficam no SQLite (setting `saved_views`, JSON): estado do app so no banco (invariante 4).

extension SkillKind: Codable {}
extension CatalogItem.Health: Codable {}
extension CatalogCriteria.OriginRule: Codable {}



/// Por qual campo a lista e dividida em secoes.
public enum Grouping: String, Codable, CaseIterable, Sendable {
    case none, health, origin, kind, theme, tool
    public var label: String {
        switch self {
        case .none: "Sem grupos"; case .health: "Estado"; case .origin: "Origem"; case .kind: "Tipo"; case .theme: "Tema"; case .tool: "Ferramenta (1ª)"
        }
    }

    /// Titulo do grupo de um item. Origem agrupa pela FONTE (repositorio/plugin), nao pelo texto inteiro.
    public func key(_ i: CatalogItem) -> String {
        switch self {
        case .none: ""
        case .health: i.healthTitle
        case .origin:
            switch i.provenance {
            case .npx(let o): "npx skills · \(o)"
            case .plugin(let p), .copyOfPlugin(let p): "plugin · \(p)"
            case .bundled(let t): "embutida em \(t)"
            case .unknown: "origem desconhecida"
            }
        case .kind: i.kind == .plugin ? "Plugin" : "Skill solta"
        case .theme: i.theme ?? "Sem tema"
        case .tool: i.harnesses.first ?? "Nenhuma ferramenta"
        }
    }

    /// Grupos na ordem: estado do mais grave ao ok; os demais por nome (o "sem ..." por ultimo). Itens mantem a ordem recebida.
    public func groups(_ items: [CatalogItem]) -> [(title: String, items: [CatalogItem])] {
        guard self != .none else { return [("", items)] }
        var order: [String] = [], by: [String: [CatalogItem]] = [:], rank: [String: Int] = [:]
        for i in items {
            let k = key(i)
            if by[k] == nil { order.append(k) }
            by[k, default: []].append(i)
            if self == .health { rank[k] = max(rank[k] ?? 0, i.health.rawValue) }
        }
        let last: Set<String> = ["Sem tema", "Nenhuma ferramenta", "origem desconhecida"]
        let sorted = order.sorted { a, b in
            if self == .health, rank[a] != rank[b] { return (rank[a] ?? 0) > (rank[b] ?? 0) }
            if last.contains(a) != last.contains(b) { return !last.contains(a) }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        return sorted.map { ($0, by[$0] ?? []) }
    }
}

/// Filtro por valor de coluna, como o "filtrar por selecao" do Access: `Estado = Descricao longa`, `Origem != plugin · vercel`...
/// Varios se somam (E). Ferramenta: "contem" (a skill e vista por ela) ou "nao contem".
public struct ColumnFilter: Codable, Hashable, Identifiable, Sendable {
    public enum Column: String, Codable, CaseIterable, Sendable {
        case health, origin, kind, theme, tool
        public var label: String { switch self { case .health: "Estado"; case .origin: "Origem"; case .kind: "Tipo"; case .theme: "Tema"; case .tool: "Ferramenta" } }
    }
    public var id: String { "\(column.rawValue)|\(exclude)|\(value)" }
    public let column: Column
    public let value: String
    public let exclude: Bool
    public init(column: Column, value: String, exclude: Bool) { self.column = column; self.value = value; self.exclude = exclude }

    /// Os valores de uma coluna para um item (ferramenta: todas; o resto: um so).
    public static func values(_ c: Column, _ i: CatalogItem) -> [String] {
        switch c {
        case .health: [i.healthTitle]
        case .origin: [Grouping.origin.key(i)]
        case .kind: [Grouping.kind.key(i)]
        case .theme: [Grouping.theme.key(i)]
        case .tool: i.harnesses
        }
    }
    public func matches(_ i: CatalogItem) -> Bool { Self.values(column, i).contains(value) != exclude }
    public var label: String { "\(column.label) \(exclude ? "≠" : "=") \(value)" }
}

public struct SavedView: Codable, Identifiable, Equatable, Sendable {
    public var id: String { name }
    public var name: String
    public var filter: CatalogFilter
    public var criteria: CatalogCriteria
    public var query: String
    public var grouping: Grouping
    public init(name: String, filter: CatalogFilter, criteria: CatalogCriteria, query: String, grouping: Grouping) {
        self.name = name; self.filter = filter; self.criteria = criteria; self.query = query; self.grouping = grouping
    }
}

public extension Database {
    /// JSON corrompido PROPAGA (nunca vira "nenhuma visao" e depois sobrescreve as do usuario).
    func savedViews() throws -> [SavedView] {
        guard let s = try setting("saved_views"), !s.isEmpty else { return [] }
        return try JSONDecoder().decode([SavedView].self, from: Data(s.utf8))
    }

    /// Salva (ou substitui pelo mesmo nome) e devolve a lista nova.
    @discardableResult
    func saveView(_ v: SavedView) throws -> [SavedView] {
        var all = try savedViews().filter { $0.name != v.name }
        all.append(v)
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        try set("saved_views", String(decoding: try JSONEncoder().encode(all), as: UTF8.self))
        return all
    }

    @discardableResult
    func deleteView(_ name: String) throws -> [SavedView] {
        let all = try savedViews().filter { $0.name != name }
        try set("saved_views", String(decoding: try JSONEncoder().encode(all), as: UTF8.self))
        return all
    }
}
