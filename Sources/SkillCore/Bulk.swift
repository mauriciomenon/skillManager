import Foundation

// MARK: Filtros combinaveis (barra acima da lista). Todos os grupos se somam (E); dentro de um grupo vale "qualquer um" (OU).
public struct CatalogCriteria: Equatable, Sendable, Codable {
    /// Filtro por DE ONDE a skill vem (ver `CatalogItem.Provenance`), nao so "tem ou nao entrada no lock".
    public enum OriginRule: String, CaseIterable, Sendable { case any, npx, plugin, bundled, unknown
        public var label: String {
            switch self {
            case .any: "Qualquer origem"; case .npx: "Instalada pelo npx skills"; case .plugin: "Plugin (ou cópia de plugin)"
            case .bundled: "Embutida na ferramenta"; case .unknown: "Origem desconhecida"
            }
        }
    }
    public var tools: Set<String> = []                 // vazio = sem filtro; senao, vista por QUALQUER uma destas
    public var noTool = false                          // so skills que NENHUMA ferramenta usa (so existem no deposito/pasta)
    public var kinds: Set<SkillKind> = []
    public var healths: Set<CatalogItem.Health> = []
    public var origin: OriginRule = .any
    public init() {}

    public var isActive: Bool { !tools.isEmpty || noTool || !kinds.isEmpty || !healths.isEmpty || origin != .any }
    /// Quantos grupos de filtro estao ligados (o selo da barra).
    public var activeCount: Int { [!tools.isEmpty, noTool, !kinds.isEmpty, !healths.isEmpty, origin != .any].filter { $0 }.count }

    public func matches(_ i: CatalogItem) -> Bool {
        if !tools.isEmpty, tools.isDisjoint(with: i.harnesses) { return false }
        if noTool, !i.harnesses.isEmpty { return false }
        if !kinds.isEmpty, !kinds.contains(i.kind) { return false }
        if !healths.isEmpty, !healths.contains(i.health) { return false }
        switch (origin, i.provenance) {
        case (.any, _), (.npx, .npx), (.plugin, .plugin), (.plugin, .copyOfPlugin), (.bundled, .bundled), (.unknown, .unknown): return true
        default: return false
        }
    }
}

// MARK: Sugestoes automaticas: o app olha o disco e propoe o que CONSERTA; o usuario aprova UM plano agregado.
public struct Suggestion: Identifiable, Sendable {
    public enum Kind: String, Sendable { case restoreVerified, repairLinks, removeDeadLinks, removeMisplaced, removeReappeared }
    public var id: String { kind.rawValue }
    public let kind: Kind
    public let items: [CatalogItem]
    public init(kind: Kind, items: [CatalogItem]) { self.kind = kind; self.items = items }
    public var title: String {
        let n = items.count
        switch kind {
        case .restoreVerified: return "Restaurar \(n) skill\(n == 1 ? "" : "s") perdida\(n == 1 ? "" : "s") de cópia verificada"
        case .repairLinks: return "Reapontar links quebrados de \(n) skill\(n == 1 ? "" : "s") à pasta global"
        case .removeDeadLinks: return "Remover links órfãos de \(n) skill\(n == 1 ? "" : "s") que não existem em lugar nenhum"
        case .removeMisplaced: return "Tirar \(n) skill\(n == 1 ? "" : "s") restrita\(n == 1 ? "" : "s") de ferramentas fora da regra"
        case .removeReappeared: return "Tirar de novo \(n) skill\(n == 1 ? "" : "s") que voltaram a ferramentas de onde você tirou"
        }
    }
    public var detail: String {
        switch kind {
        case .restoreVerified: "O conteúdo da cópia bate com o hash do lock. O app copia e nunca sobrescreve."
        case .repairLinks: "A pasta de mesmo nome existe na pasta global: só o apontamento do link muda."
        case .removeDeadLinks: "Sem cópia, sem origem no lock e sem pasta na pasta global: só sobram links apontando para o nada."
        case .removeMisplaced: "Só links são removidos; ferramentas que leem a pasta global direto ou compartilham o link com uma permitida ficam de fora."
        case .removeReappeared: "O `skills update` reinstala em todas as ferramentas detectadas e recria os atalhos que você tirou. Só esses atalhos saem de novo."
        }
    }
}

public extension Database {
    /// O que o app consegue consertar SOZINHO agora (cada grupo so aparece se tem item e passo seguro). Somente leitura.
    func suggestions(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> [Suggestion] {
        try withAllowedRoots(lock: lock, home: home) { try suggestionsBody(lock: lock, home: home) }
    }

    private func suggestionsBody(lock: LockFile, home: URL) throws -> [Suggestion] {
        let items = try catalog(), lost = try restoreCandidates()
        var restore: [CatalogItem] = [], repair: [CatalogItem] = [], dead: [CatalogItem] = [], misplaced: [CatalogItem] = [], back: [CatalogItem] = []
        for i in items {
            if i.broken {
                if lost[i.dir]?.contains(where: \.autoRestorable) == true { restore.append(i) }
                else if !(try planRepairLinks(i, lock: lock, home: home).steps.isEmpty) { repair.append(i) }
                else if i.origin == nil, !(try planRemoveBrokenLinks(i, lock: lock, home: home).steps.isEmpty) { dead.append(i) }
            } else if !i.misplacedTools.isEmpty, !(try planRemoveMisplaced(i, lock: lock, home: home).steps.isEmpty) { misplaced.append(i) }
            if !i.broken, !i.reappearedTools.isEmpty,
               !(try planRemoveFromTools(i, tools: Set(i.reappearedTools), lock: lock, home: home).steps.isEmpty) { back.append(i) }
        }
        return [(Suggestion.Kind.restoreVerified, restore), (.repairLinks, repair), (.removeDeadLinks, dead), (.removeMisplaced, misplaced), (.removeReappeared, back)]
            .filter { !$0.1.isEmpty }.map { Suggestion(kind: $0.0, items: $0.1) }
    }

    /// Plano AGREGADO de varios itens (sugestao ou selecao em massa). Passos de links; restaurar nao e plano de links.
    func bulkPlan(_ kind: Suggestion.Kind, items: [CatalogItem], lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> LinkPlan {
        try withAllowedRoots(lock: lock, home: home) {
            var plan = LinkPlan(), seen = Set<String>()
            for i in items {
                let p: LinkPlan
                switch kind {
                case .repairLinks: p = try planRepairLinks(i, lock: lock, home: home)
                case .removeDeadLinks: p = try planRemoveBrokenLinks(i, lock: lock, home: home)
                case .removeMisplaced: p = try planRemoveMisplaced(i, lock: lock, home: home)
                case .removeReappeared: p = try planRemoveFromTools(i, tools: Set(i.reappearedTools), lock: lock, home: home)
                case .restoreVerified: continue
                }
                plan.steps += p.steps.filter { seen.insert($0.path).inserted }
                plan.refused += p.refused
            }
            return plan
        }
    }

    /// Restaura, de uma vez, cada skill perdida que tem copia VERIFICADA (nunca nao verificada). Para na primeira falha de banco; recusas
    /// por skill (ja existe, link no caminho...) viram contagem, nao excecao.
    func restoreVerified(_ items: [CatalogItem], lock: LockFile = .standard()) throws -> (restored: [String], refused: [String]) {
        let lost = try restoreCandidates()
        var ok: [String] = [], bad: [String] = []
        for i in items {
            guard let c = lost[i.dir]?.first(where: \.autoRestorable) else { bad.append(i.dir); continue }
            do { try restore(c, depot: lock.skillsDir); ok.append(i.dir) } catch let e as Restore.Refused { _ = e; bad.append(i.dir) }
        }
        return (ok, bad)
    }
}
