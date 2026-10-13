import SwiftUI
import SkillCore

/// Estado da UI. Todo trabalho pesado (scan/sqlite) roda em Task fora da main; as views so renderizam `items`.
@MainActor @Observable final class Model {
    enum SidebarItem: Hashable { case filter(CatalogFilter), recovery, folders, history, view(String) }
    struct BackupRow: Identifiable, Equatable {
        let url: URL; let date: Date; let kind: String; let verification: BackupVerification; var rehearsal: Bool?
        var id: String { url.path }
    }
    /// Reconstrucao do lock (ciclo E): o plano atual (se ha o que acrescentar) e a folha de aprovacao do diff.
    struct RebuildBox: Identifiable { let id = UUID(); let plan: LockRebuildPlan }
    var rebuildPlan: LockRebuildPlan?
    var rebuilding: RebuildBox?
    var backupRows: [BackupRow] = []
    var confirmingLockRestore: BackupRow?
    var recoveries: [Database.Row] = []              // diario duravel (restaurar, links, comandos do CLI, mudancas de evidencia)
    var logRows: [Database.Row] = []                 // log ciclico (erros e avisos do app)
    // Instalar/atualizar/remover = o CLI `skills` (o app delega; nunca vira dono do conteudo). Lancadores descobertos fora da main.
    var launchers: [SkillsLauncher] = []
    var cliPlan: CLIPlan?
    var cliReport: CLIReport?
    var installing = false                           // folha "Instalar…"
    var running = false
    var proposedFolders: [RootProposal] = []         // pastas fora do catalogo que o app ENCONTROU (nada e lido ate o usuario aprovar)
    var approvedFolders: [RootProposal] = []

    var items: [CatalogItem] = []
    var query = "" { didSet { if query != oldValue { refreshBodySearch() } } }
    /// "Buscar no conteudo": a busca tambem le o SKILL.md inteiro (fora da main thread, com atraso enquanto digita).
    var searchBody = false { didSet { refreshBodySearch() } }
    var bodyHits: Set<String> = []
    var bodySearching = false
    var bodyUnreadable = 0
    private var bodyTask: Task<Void, Never>?

    func refreshBodySearch() {
        bodyTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard searchBody, q.count >= 2 else { bodyHits = []; bodySearching = false; bodyUnreadable = 0; return }
        let targets = items.filter { !$0.broken }.flatMap { i in i.keys.map { (id: i.id, dir: $0) } }
        let regex = useRegex
        if regex && !Search.validate(regex: q) { bodyHits = []; bodySearching = false; return }
        bodySearching = true
        bodyTask = Task {
            try? await Task.sleep(for: .milliseconds(250))     // espera parar de digitar; cancelado = nova busca ja comecou
            if Task.isCancelled { return }
            let worker = Task.detached(priority: .userInitiated) { SkillDoc.bodyMatches(targets, query: q, regex: regex) }
            let r = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, q == query.trimmingCharacters(in: .whitespaces) else { return }
            bodyHits = r.hits; bodyUnreadable = r.unreadable; bodySearching = false
        }
    }
    var grouping: Grouping = .none
    /// Filtros por valor de coluna ("filtrar por selecao" do Access), somados.
    var columnFilters: [ColumnFilter] = []
    func addColumnFilter(_ f: ColumnFilter) { if !columnFilters.contains(f) { columnFilters.append(f) } }
    /// Ferramentas ja marcadas quando a folha "Tirar de ferramentas" abre (ex.: clique direito em "Onde aparece").
    var multiRemovalPreset: Set<String> = []
    /// Modo da busca do topo: aproximada (com tolerancia 0 = exata ... 1 = frouxa) ou regex.
    var useRegex = false { didSet { refreshBodySearch() } }
    var fuzziness = 0.5
    var regexError: Bool { useRegex && !query.isEmpty && !Search.validate(regex: query) }
    var savedViews: [SavedView] = []
    var sidebar: SidebarItem = .filter(.all)
    var filter: CatalogFilter { if case .filter(let f) = sidebar { f } else { .all } }
    var lost: [String: [RestoreCandidate]] = [:]     // skills que o lock conhece e o deposito perdeu, com copias reais achadas
    var canUndo = false
    var proposal: Proposal?
    /// Grupo de itens alvo de uma folha (restricao, tema, restaurar em lote): vale para 1 ou para a selecao inteira.
    struct ItemGroup: Identifiable { let id = UUID(); let items: [CatalogItem] }
    var editingRestriction: ItemGroup?
    var editingTheme: ItemGroup?
    var editingTools: ItemGroup?                     // folha "Ferramentas desta skill" (ligar/desligar por atalho)
    var openDoc: ItemGroup?                        // folha do SKILL.md: ler o arquivo e corrigir description/name
    var confirmingRestore: ItemGroup?                // restaurar em lote (so copias VERIFICADAS) aguardando confirmacao
    var restoring: RestoreCandidate?                 // candidata NAO verificada aguardando confirmacao explicita
    /// Ordem da tabela (clique no cabecalho da coluna); varios criterios se empilham.
    var sortOrder: [KeyPathComparator<CatalogItem>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]
    var toolInfos: [String: ToolInfo] = [:]          // como cada ferramenta esta instalada (brew, npm, app...)
    var toolPlans: [String: ToolRemovalPlan] = [:]   // o que dá para tirar de cada ferramenta, por tipo de instalacao
    var removingFromTool: ToolRemovalBox?
    struct ToolRemovalBox: Identifiable { let id = UUID(); let plan: ToolRemovalPlan; let scoped: Bool }
    var criteria = CatalogCriteria()
    var suggestions: [Suggestion] = []
    var selection: Set<String> = [] { didSet { if selection != oldValue { Task { await loadDetail() } } } }
    var detail: CatalogDetail?
    var paletteName: String? = nil          // nil = visual nativo do macOS
    var status = "pronto"
    var scanning = false
    private var db: Database?
    var databaseForCLI: Database? { db }
    private var generation = 0   // descarta resultado de scan antigo quando dois rescans se sobrepoem

    var skin: Skin { Skin(palette: paletteName.map(Palette.named)) }
    /// A skill do painel de detalhe: so existe com EXATAMENTE uma selecionada (com varias, o painel mostra as acoes em massa).
    var selected: CatalogItem? { selection.count == 1 ? items.first { $0.id == selection.first } : nil }
    /// Selecao presa ao que esta VISIVEL: um filtro novo nunca deixa uma acao em massa agir sobre itens que o usuario nao esta vendo.
    var selectedItems: [CatalogItem] { visible.filter { selection.contains($0.id) } }

    func selectAllVisible() { selection = Set(visible.map(\.id)) }
    func clearSelection() { selection = [] }
    func invertSelection() { selection = Set(visible.map(\.id)).subtracting(selection) }
    func clearFilters() { criteria = CatalogCriteria(); query = ""; sidebar = .filter(.all) }

    /// Decisao que so o usuario pode tomar (nunca automatica): o app mostra o motivo e pede confirmacao.
    /// A aprovacao fica presa ao NUMERO que o usuario viu: se o disco mudou e o resultado e outro, o app pergunta de novo.
    enum Pending: Equatable, Sendable {
        case acceptLockBaseline(count: Int)             // lock encolheu >50% (ou esvaziou): foi de proposito?
        case acceptInventoryShrink(from: Int, to: Int)  // inventario cairia >50%: foi de proposito?
        var message: String {
            switch self {
            case .acceptLockBaseline(let n): "O lock do npx skills agora tem \(n) entradas (antes tinha bem mais). Aceitar como novo normal?"
            case .acceptInventoryShrink(let a, let b): "O inventario cairia de \(a) para \(b) skills. Aceitar a reducao?"
            }
        }
    }
    var pending: Pending?

    // MARK: Derivados (puros, baratos: a lista e de poucos milhares)
    var visible: [CatalogItem] {
        var out = items.filter { i in filter.matches(i) && criteria.matches(i) && columnFilters.allSatisfy { $0.matches(i) } }
        if !query.isEmpty {
            if useRegex {
                // Regex (sem diferenciar maiusculas) em nome, descricao, origem e aviso. Invalida = nada (a barra mostra o erro).
                guard let re = try? NSRegularExpression(pattern: query, options: [.caseInsensitive]) else { return [] }
                func m(_ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
                out = out.filter { i in m(i.name) || bodyHits.contains(i.id) || m(i.description) || m(i.provenanceLabel) || m(i.healthTitle) }
            } else {
                // Nome aproximado (tolerancia ajustavel) E texto literal na descricao, origem e aviso.
                let hit = Set(Search.run(out.map(\.name), query: query, mode: .fuzzy(tolerance: fuzziness)))
                out = out.filter { i in
                    hit.contains(i.name) || bodyHits.contains(i.id) || i.description.localizedCaseInsensitiveContains(query)
                        || i.provenanceLabel.localizedCaseInsensitiveContains(query) || i.healthTitle.localizedCaseInsensitiveContains(query)
                }
            }
        }
        return out.sorted(using: sortOrder)
    }
    /// Skills que o lock conhece e o deposito perdeu: com copia achada (restaurar) ou so com origem (reinstalar pelo CLI).
    var lostNames: [String] { Set(lost.keys).union(items.filter { $0.broken && $0.origin != nil }.map(\.dir)).sorted() }
    func origin(ofLost name: String) -> String? { items.first { $0.broken && $0.dir == name }?.origin }
    func count(_ f: CatalogFilter) -> Int { items.lazy.filter { f.matches($0) }.count }
    var tools: [String] { Array(Set(items.flatMap(\.harnesses))).sorted() }
    var themes: [String] { Array(Set(items.compactMap(\.theme))).sorted() }
    var projects: [String] { Array(Set(items.flatMap(\.projects))).sorted() }

    // MARK: Acoes
    /// Confirmado pelo usuario, para a decisao EXATA que o dialogo mostrou (`p`); se `pending` mudou desde entao, nada acontece.
    func accept(_ p: Pending) async {
        guard let db, pending == p else { return }
        pending = nil
        do {
            switch p {
            case .acceptLockBaseline(let n): try await db.acceptLockBaseline(count: n); await rescan()
            case .acceptInventoryShrink(_, let to): await rescan(shrinkApprovedTo: to)
            }
            try? await db.log("info", "usuario aceitou: \(p)")
        } catch { status = "erro: \(error)" }
    }

    // MARK: Acoes sobre links (plano -> aprovacao -> aplicacao -> desfazer). Nada muda no disco antes de "Aplicar".
    struct Proposal: Identifiable {
        let id = UUID(); let kind: Suggestion.Kind; let items: [CatalogItem]; let plan: LinkPlan
        var customTitle: String? = nil   // planos que nao sao sugestao (ex.: ligar/desligar ferramentas)
        /// Ligar/desligar por ferramenta: ao aplicar, lembra onde o usuario TIROU (e esquece onde religou). Ver `tool_exclusion`.
        var toolChange: (dir: String, kind: SkillKind, add: Set<String>, remove: Set<String>)? = nil
        var title: String {
            if let customTitle { return customTitle }
            if items.count == 1, let i = items.first {
                switch kind {
                case .removeMisplaced: return "Remover links de “\(i.name)” fora da regra"
                case .removeReappeared: return "Tirar “\(i.name)” de novo de \(i.reappearedTools.joined(separator: ", "))"
                case .repairLinks: return "Reapontar links quebrados de “\(i.name)” à pasta global"
                case .removeDeadLinks: return "Remover links quebrados de “\(i.name)”"
                case .restoreVerified: return "Restaurar “\(i.name)”"
                }
            }
            return Suggestion(kind: kind, items: items).title
        }
    }

    /// Plano de links para 1 ou N itens (sugestao automatica ou selecao em massa). Nada muda antes de "Aplicar".
    func propose(_ kind: Suggestion.Kind, items: [CatalogItem]) {
        guard let db, !items.isEmpty else { return }
        if kind == .restoreVerified { confirmingRestore = ItemGroup(items: items); return }
        Task {
            do { proposal = Proposal(kind: kind, items: items, plan: try await db.bulkPlan(kind, items: items)) }
            catch { status = "não foi possível planejar: \(error)" }
        }
    }

    /// Ligar/desligar a skill em ferramentas: vira um plano de atalhos que o usuario revisa e aplica (com desfazer) na folha de sempre.
    func proposeToolLinks(_ item: CatalogItem, add: Set<String>, remove: Set<String>) {
        guard let db, !(add.isEmpty && remove.isEmpty) else { return }
        editingTools = nil
        Task {
            do {
                let plan = try await db.planToolLinks(item, add: add, remove: remove)
                proposal = Proposal(kind: .removeMisplaced, items: [item], plan: plan, customTitle: "Ferramentas de “\(item.name)”: ligar \(add.count), desligar \(remove.count)",
                                    toolChange: (item.dir, item.kind, add, remove))
            } catch { status = "não foi possível planejar: \(error)" }
        }
    }

    /// Liga/desliga favorita (vale para 1 ou para a selecao inteira) e atualiza a lista na hora.
    func toggleFavorite(_ targets: [CatalogItem]) {
        guard let db, !targets.isEmpty else { return }
        let on = !targets.allSatisfy(\.favorite)
        Task {
            do {
                for t in targets { try await db.setFavorite(t.dir, kind: t.kind, on) }
                items = try await db.catalog()
            } catch { status = "favorita não salva: \(error)" }
        }
    }

    /// Protege/libera (por nome de pasta). Protegida: nenhuma acao a tira de ferramenta nem a desinstala.
    func setProtected(_ targets: [CatalogItem], _ on: Bool) {
        guard let db, !targets.isEmpty else { return }
        Task {
            do {
                for d in Set(targets.map(\.dir)) { try await db.setProtected(d, on) }
                items = try await db.catalog()
                status = "\(targets.count) skill(s) \(on ? "protegida(s)" : "liberada(s)")"
            } catch { status = "proteção não salva: \(error)" }
        }
    }

    // MARK: Visoes salvas (filtro da lateral + filtros + busca + agrupamento)
    func saveCurrentView(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let db, !name.isEmpty else { return }
        let v = SavedView(name: name, filter: filter, criteria: criteria, query: query, grouping: grouping)
        Task {
            do { savedViews = try await db.saveView(v); status = "visão “\(name)” salva" } catch { status = "visão não salva: \(error)" }
        }
    }
    func applyView(_ name: String) {
        guard let v = savedViews.first(where: { $0.name == name }) else { return }
        sidebar = .filter(v.filter); criteria = v.criteria; query = v.query; grouping = v.grouping
    }
    func deleteView(_ name: String) {
        guard let db else { return }
        Task { do { savedViews = try await db.deleteView(name) } catch { status = "visão não apagada: \(error)" } }
    }

    func restoreVerified(_ items: [CatalogItem]) {
        guard let db else { return }
        confirmingRestore = nil
        Task {
            do {
                let r = try await db.restoreVerified(items)
                status = "\(r.restored.count) restaurada(s)" + (r.refused.isEmpty ? "" : ", \(r.refused.count) recusada(s)")
                await rescan(); await refreshActions()
            } catch { status = "erro ao restaurar: \(error)" }
        }
    }

    func applyProposal(_ p: Proposal) {
        guard let db, proposal?.id == p.id else { return }
        proposal = nil
        Task {
            do {
                let r = try await db.applyLinks(p.plan)
                status = "\(r.applied.count) link(s) alterado(s)" + (r.refused.isEmpty ? "" : ", \(r.refused.count) recusado(s)")
                if let c = p.toolChange {
                    try await db.setExcluded(c.dir, kind: c.kind, tools: c.remove, true)
                    try await db.setExcluded(c.dir, kind: c.kind, tools: c.add, false)
                }
                await rescan(); await refreshActions()
            } catch { status = "erro ao aplicar: \(error)" }
        }
    }

    func undoLast() {
        guard let db else { return }
        Task {
            do {
                let r = try await db.undoLastBatch()
                status = "desfeito: \(r.links) atalho(s)" + (r.trash > 0 ? ", \(r.trash) pasta(s) voltaram da Lixeira" : "") + (r.refused == 0 ? "" : ", \(r.refused) recusado(s)")
                await rescan(); await refreshActions()
            } catch { status = "erro ao desfazer: \(error)" }
        }
    }

    // MARK: Tirar skills de UMA ferramenta (atalho some; copia vai para a Lixeira; pasta propria so se marcada)
    func loadToolPlan(_ tool: String) async {
        guard let db else { return }
        if let p = try? await db.toolRemovalPlan(tool: tool) { toolPlans[tool] = p }
        await loadConfigRefs()
    }

    // MARK: Entradas por skill na config da ferramenta (Codex config.toml, Claude settings.json)
    var configRefs: [ConfigRef] = []
    var configRefsError: String?
    var reviewingConfig: String?                     // ferramenta cuja folha de entradas esta aberta
    func loadConfigRefs() async {
        let claudeSees = Set(items.filter { $0.harnesses.contains("claude-code") }.flatMap { [$0.dir, $0.name] })
        let home = FileManager.default.homeDirectoryForCurrentUser
        do { configRefs = try await Task.detached { try ToolConfig.refs(home: home, claudeSkills: claudeSees) }.value; configRefsError = nil }
        catch { configRefs = []; configRefsError = "\(error)" }   // config ilegivel: dizer, nunca tratar como "sem entradas"
    }
    /// Nomes desligados no Claude Code (`skillOverrides` = "off").
    var claudeOff: Set<String> { Set(configRefs.filter { $0.kind == .claudeOverride && $0.value == "off" }.map(\.key)) }

    /// Desliga/religa SO no Claude (settings.json, com backup). Nao mexe em pasta, link, lock nem outras ferramentas.
    func setClaudeOff(_ targets: [CatalogItem], off: Bool) {
        let names = Set(targets.map(\.name))
        guard !names.isEmpty else { return }
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        let home = FileManager.default.homeDirectoryForCurrentUser
        Task {
            do {
                try await Task.detached { try ToolConfig.setClaudeOff(names, off: off, home: home, backup: backup) }.value
                status = "\(names.count) skill(s) \(off ? "desligada(s)" : "religada(s)") no Claude (settings.json; backup feito antes). Reinicie o Claude Code para valer."
                do { try await db?.log("info", "claude \(off ? "off" : "on"): \(names.sorted().joined(separator: ", "))") } catch { status += " — log falhou: \(error)" }
            } catch { status = "settings.json do Claude não alterado: \(error)" }
            await loadConfigRefs()
        }
    }

    func cleanConfigRefs(_ refs: [ConfigRef]) {
        guard !refs.isEmpty else { return }
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        Task {
            do {
                let n = try await Task.detached { try ToolConfig.clean(refs, backup: backup) }.value
                status = "\(n) entrada(s) removida(s) da config (backup feito antes)"
                do { try await db?.log("info", "config: removidas \(refs.map(\.key).joined(separator: ", "))") } catch { status += " — log falhou: \(error)" }
            } catch { status = "config não alterada: \(error)" }
            await loadConfigRefs()
        }
    }

    /// `onlySelected`: limita as skills as que estao selecionadas na lista.
    func openToolRemoval(tool: String, onlySelected: Bool) {
        guard let db else { return }
        let dirs: Set<String>? = onlySelected ? Set(selectedItems.map(\.dir)) : nil
        Task {
            do { removingFromTool = ToolRemovalBox(plan: try await db.toolRemovalPlan(tool: tool, dirs: dirs), scoped: onlySelected) }
            catch { status = "não foi possível planejar: \(error)" }
        }
    }

    /// Lembra onde o usuario tirou (atalho/copia/pasta incluidos no plano): um `skills update` depois recria e o app avisa.
    private func rememberRemoval(_ p: ToolRemovalPlan, include: Set<ToolRemovalPlan.Action>) async throws {
        guard let db else { return }
        for dir in Set(p.entries.filter { include.contains($0.action) && $0.action.applicable }.map(\.dir)) {
            try await db.setExcluded(dir, kind: .pure, tools: [p.tool], true)
        }
    }

    // MARK: Tirar a selecao de VARIAS ferramentas numa acao (uma leva: um desfazer volta tudo)
    var multiRemoval: ItemGroup?
    /// Plano por ferramenta, so das pastas selecionadas. Somente leitura.
    func multiToolPlans(_ items: [CatalogItem], tools: [String]) async -> [ToolRemovalPlan] {
        guard let db else { return [] }
        let dirs = Set(items.map(\.dir))
        var out: [ToolRemovalPlan] = []
        for t in tools {
            do { out.append(try await db.toolRemovalPlan(tool: t, dirs: dirs)) } catch { status = "\(t): não foi possível planejar: \(error)" }
        }
        return out
    }
    /// Aplica todos os planos na MESMA leva; no Claude, o que nao sai por atalho (le a pasta global direto) e desligado no settings.json.
    func applyMultiToolRemoval(_ plans: [ToolRemovalPlan], include: Set<ToolRemovalPlan.Action>, claudeOffNames: Set<String>) {
        guard let db else { return }
        multiRemoval = nil
        let batch = UUID().uuidString
        Task {
            var links = 0, trashed = 0, refused = 0
            for p in plans {
                do {
                    let r = try await db.applyToolRemoval(p, include: include, batch: batch)
                    try await rememberRemoval(p, include: include)
                    links += r.linksRemoved; trashed += r.trashed; refused += r.refused.count
                } catch { status = "\(p.tool): erro ao remover: \(error)"; refused += 1 }
            }
            status = "\(plans.count) ferramenta(s): \(links) atalho(s) removido(s), \(trashed) pasta(s) na Lixeira" + (refused == 0 ? "" : ", \(refused) recusado(s)")
            await rescan(); await refreshActions()
            if !claudeOffNames.isEmpty { setClaudeOff(items.filter { claudeOffNames.contains($0.name) }, off: true) }
        }
    }

    func applyToolRemoval(_ plan: ToolRemovalPlan, include: Set<ToolRemovalPlan.Action>) {
        guard let db else { return }
        removingFromTool = nil
        Task {
            do {
                let r = try await db.applyToolRemoval(plan, include: include)
                try await rememberRemoval(plan, include: include)
                status = "\(plan.tool): \(r.linksRemoved) atalho(s) removido(s), \(r.trashed) pasta(s) na Lixeira" + (r.refused.isEmpty ? "" : ", \(r.refused.count) recusado(s)")
                await rescan(); await refreshActions(); await loadToolPlan(plan.tool)
            } catch { status = "erro ao remover: \(error)" }
        }
    }

    func detectTools() async {
        let found = await Task.detached(priority: .utility) { () -> [String: ToolInfo] in
            Dictionary(Harnesses.everything.map { ($0.id, ToolDetect.info($0)) }, uniquingKeysWith: { a, _ in a })
        }.value
        toolInfos = found
    }

    /// Regra "so estas ferramentas" (`nil`/vazio remove). Validada contra o catalogo: nome errado nunca vira restricao silenciosa.
    func setRestriction(_ group: [CatalogItem], tools: [String]?) {
        guard let db else { return }
        editingRestriction = nil
        Task {
            do {
                for i in group { try await db.setCompat(i.dir, kind: i.kind, tools: tools, validateAgainstCatalog: true) }
                items = try await db.catalog()
                await refreshActions()
                let n = group.count == 1 ? "“\(group[0].name)”" : "\(group.count) skills"
                status = (tools?.isEmpty ?? true) ? "restrição removida de \(n)" : "\(n) restrita(s) a \(tools!.joined(separator: ", "))"
            } catch { status = "restrição não salva: \(error)" }
        }
    }

    /// Tema (tag livre) para 1 ou N skills; vazio/nil limpa.
    func setTheme(_ group: [CatalogItem], _ theme: String?) {
        guard let db else { return }
        editingTheme = nil
        let t = theme?.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                for i in group { try await db.setTheme(i.dir, kind: i.kind, (t?.isEmpty ?? true) ? nil : t) }
                items = try await db.catalog()
                status = (t?.isEmpty ?? true) ? "tema removido de \(group.count)" : "tema “\(t!)” em \(group.count) skill(s)"
            } catch { status = "tema não salvo: \(error)" }
        }
    }

    func restore(_ c: RestoreCandidate, confirmedUnverified: Bool = false) {
        guard let db else { return }
        restoring = nil
        Task {
            do {
                let dest = try await db.restore(c, depot: LockFile.standard().skillsDir, allowUnverified: confirmedUnverified)
                status = "“\(c.name)” restaurada em \(dest.path)"
                await rescan(); await refreshActions()
            } catch { status = "restauração recusada: \(error)" }
        }
    }

    /// Estado que depende do banco e nao do scan: ha o que desfazer? o que o deposito perdeu?
    func refreshActions() async {
        guard let db else { return }
        let links = (try? await db.lastLinkBatch())?.isEmpty == false
        let trash = (try? await db.lastTrashBatch())?.isEmpty == false
        canUndo = links || trash
        lost = (try? await db.restoreCandidates()) ?? [:]
        suggestions = (try? await db.suggestions()) ?? []
        rebuildPlan = (try? await db.lockRebuildPlan()).flatMap { $0.isEmpty ? nil : $0 }
        if let r = try? await db.rootProposals() { proposedFolders = r.proposed; approvedFolders = r.approved }
        recoveries = (try? await db.recoveries(limit: 500)) ?? []
        logRows = (try? await db.recentLog(300)) ?? []
        await refreshBackups()
    }

    /// Aplica SO as entradas que o usuario marcou no diff; o core revalida contra o disco e recusa se algo mudou.
    func applyRebuild(_ plan: LockRebuildPlan, names: Set<String>) {
        guard let db else { return }
        rebuilding = nil
        var p = plan; p.add = plan.add.filter { names.contains($0.name) }
        guard !p.add.isEmpty else { return }
        Task {
            do {
                let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
                let added = try await db.applyLockRebuild(p, backup: backup)
                status = "lock reconstruído: \(added.count) entrada(s) acrescentada(s)"
                await rescan(); await refreshActions(); await refreshBackups()
            } catch { status = "reconstrução recusada: \(error)" }
        }
    }

    // MARK: Backups verificaveis (ciclo C): verificar, ensaiar a restauracao, restaurar o lock de um snapshot que PROVA estar completo
    func refreshBackups() async {
        let rows = await Task.detached(priority: .utility) { () -> [BackupRow] in
            let lockB = Backup(root: StateBackup.appSupport.appendingPathComponent("backups"))
            let stateB = Backup(root: StateBackup.backupRoot)
            func rows(_ b: Backup, _ kind: String) -> [BackupRow] {
                ((try? b.list()) ?? []).map { BackupRow(url: $0.url, date: $0.date, kind: kind, verification: b.verify($0.url), rehearsal: nil) }
            }
            let cfgB = Backup(root: StateBackup.appSupport.appendingPathComponent("tool-configs"))
            return (rows(lockB, "lock") + rows(stateB, "estado") + rows(cfgB, "configs")).sorted { $0.date > $1.date }
        }.value
        backupRows = rows
    }

    /// Backup verificavel agora: lock (so se o guard o considera `.ok`: nunca guarda um lock suspeito como "bom") e estado do app.
    func backupNow() {
        guard let db else { return }
        Task {
            do {
                let lock = LockFile.standard()
                guard case .ok = lock.inspect().integrity else { status = "lock fora de .ok: backup do lock não feito (não guardo lock suspeito)"; return }
                let lockB = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
                try await Task.detached { _ = try lockB.snapshot([lock.url], reason: "manual", validate: LockFile.isValidLock) }.value
                try await db.backupState(to: backupAt(StateBackup.backupRoot), file: StateBackup.stateFile)
                status = "backup feito (lock e estado)"
                await refreshBackups()
            } catch { status = "backup falhou: \(error)" }
        }
    }

    func rehearse(_ row: BackupRow) {
        Task {
            let ok = await Task.detached(priority: .utility) { () -> Bool in
                let b = Backup(root: row.kind == "lock" ? StateBackup.appSupport.appendingPathComponent("backups") : StateBackup.backupRoot)
                return b.rehearse(row.url, fileNamed: row.kind == "lock" ? LockFile.standard().url.lastPathComponent : "state.json",
                                  validate: row.kind == "lock" ? LockFile.isValidLock : StateBackup.isValid).restorable
            }.value
            if let i = backupRows.firstIndex(where: { $0.id == row.id }) { backupRows[i].rehearsal = ok }
            status = ok ? "ensaio ok: dá para restaurar deste backup" : "ensaio FALHOU: este backup não restaura"
        }
    }

    /// Restaura o lock de um snapshot (so `lock`): valida manifesto e bytes, guarda o estado atual antes (tambem reversivel).
    func restoreLock(from row: BackupRow) {
        confirmingLockRestore = nil
        Task {
            do {
                let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
                // Backup antigo SEM manifesto so restaura porque o usuario confirmou o aviso do dialogo; manifesto que nao confere nunca.
                let legacy = !row.verification.hasManifest && !row.verification.manifestCorrupt
                try await Task.detached { try LockFile.standard().restore(from: row.url, backup: backup, allowUnverified: legacy) }.value
                status = "lock restaurado de \(row.url.lastPathComponent)"
                try? await db?.recordRecovery(kind: "lock-restore", skill: "(lock)", source: row.url.path, result: "ok")
                await rescan(); await refreshActions(); await refreshBackups()
            } catch {
                status = "restauração do lock recusada: \(error)"
                try? await db?.recordRecovery(kind: "lock-restore", skill: "(lock)", source: row.url.path, result: "refused", error: "\(error)")
            }
        }
    }

    // MARK: Pastas aprovadas pelo usuario (candidatas fora do catalogo e projetos). O app nunca varre o HOME.
    func approveFolders(_ paths: [String]) {
        guard let db, !paths.isEmpty else { return }
        Task {
            do {
                try await db.approveCandidates(paths)
                status = "\(paths.count) pasta(s) aprovada(s) — reescaneando"
                await rescan(); await refreshActions()
            } catch { status = "aprovação recusada: \(error)" }
        }
    }

    func revokeFolder(_ path: String) {
        guard let db else { return }
        Task {
            do { try await db.revokeRoot(path: path); status = "pasta revogada"; await rescan(); await refreshActions() }
            catch { status = "erro ao revogar: \(error)" }
        }
    }

    /// Escolher um projeto no seletor do macOS (so o que o usuario aponta entra).
    func addProject() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = "Aprovar projeto"; p.message = "Escolha a pasta do projeto. Só .claude/skills, .agents/skills etc. dentro dela serão lidas."
        guard p.runModal() == .OK, let url = p.url, let db else { return }
        Task {
            do { try await db.approveProject(url.path); status = "projeto aprovado — reescaneando"; await rescan(); await refreshActions() }
            catch { status = "projeto recusado: \(error)" }
        }
    }

    // MARK: Politica de backup (pedido: no minimo diario; intervalo e quantidade configuraveis). Guardada no banco.
    var backupIntervalHours = 24       // 1...24: "no minimo diario"
    var backupKeep = 30                // 1...365 copias por pasta de backup
    var historyTab = 0                 // Acoes / Log / Backups / Evolucao (no modelo: o menu "Ver log" abre direto na aba)
    var stats: [StatPoint] = []
    func loadStats() async {
        guard let db else { return }
        do { stats = try await db.statSeries() } catch { status = "gráficos indisponíveis: \(error)" }
    }
    /// Menu "Ver log": barra lateral em Historico, aba Log.
    func showLog() { sidebar = .history; historyTab = 1 }
    func backupAt(_ root: URL) -> Backup { Backup(root: root, keep: backupKeep, interval: TimeInterval(backupIntervalHours) * 3600) }
    func setBackupPolicy(hours: Int, keep: Int) {
        backupIntervalHours = min(24, max(1, hours)); backupKeep = min(365, max(1, keep))
        guard let db else { return }
        let (h, k) = (backupIntervalHours, backupKeep)
        Task {
            do { try await db.set("backup_interval_hours", "\(h)"); try await db.set("backup_keep", "\(k)") }
            catch { status = "política de backup não salva: \(error)" }
        }
    }

    func setPalette(_ name: String?) {
        paletteName = name
        guard let db else { return }
        Task { do { try await db.set("palette", name ?? "") } catch { status = "tema nao salvo: \(error)" } }
    }

    /// Grava `key` no SKILL.md de TODAS as copias identicas do item (backup antes de cada uma), registra no log e reescaneia.
    /// Devolve o erro em texto (nil = ok) para a folha mostrar sem fechar.
    func saveDocField(_ item: CatalogItem, key: String, value: String) async -> String? {
        let dirs = item.keys
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        let result: String?
        do {
            let n = try await Task.detached { try SkillDoc.save(dirs: dirs, key: key, value: value, backup: backup) }.value
            result = nil
            do { try await db?.log("info", "SKILL.md de \(item.name): \(key) alterado em \(n) cópia(s)") } catch { status = "log falhou: \(error)" }
        } catch {
            result = "\(error)"
            do { try await db?.log("error", "SKILL.md de \(item.name): \(error)") } catch { status = "log falhou: \(error)" }
        }
        await rescan()   // mesmo em falha parcial: o que foi gravado tem de aparecer
        return result
    }

    func loadDetail() async {
        guard let db, let item = selected else { detail = nil; return }
        let id = item.id
        let d = try? await db.detail(of: item)
        if selected?.id == id { detail = d }
    }

    func start() async {
        do {
            let db = try Database(path: StateBackup.databaseURL.path)
            self.db = db
            if let p = try await db.setting("palette"), !p.isEmpty { paletteName = p }
            if let h = try await db.setting("backup_interval_hours").flatMap(Int.init) { backupIntervalHours = min(24, max(1, h)) }
            if let k = try await db.setting("backup_keep").flatMap(Int.init) { backupKeep = min(365, max(1, k)) }
            do { savedViews = try await db.savedViews() } catch { status = "visões salvas ilegíveis (não foram apagadas): \(error)" }
            items = try await db.catalog()  // ultimo estado conhecido aparece ANTES do scan e sobrevive a scan abortado
            await refreshActions()
            Task { await discoverLaunchers() }     // roda `--version` dos binarios: fora do caminho do scan
            Task { await detectTools() }           // quem gerencia cada ferramenta (brew/npm/app...)
            await rescan()
            await loadConfigRefs()   // estado "desligada no Claude" no painel desde o inicio
        } catch { status = "erro: \(error)" }
    }

    func rescan(shrinkApprovedTo: Int? = nil) async {
        guard let db else { return }
        generation += 1   // `pending` so e limpo quando chega um NOVO veredito (um scan abortado nao faz a decisao sumir)
        let gen = generation
        status = "escaneando…"; scanning = true
        defer { if gen == generation { scanning = false } }
        let lock = LockFile.standard()
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        let configBackup = backupAt(StateBackup.appSupport.appendingPathComponent("tool-configs"))
        struct Scan: Sendable { var scan: SkillScanner.Result; var lock: LockFile.Inspection; var backupError: String? }
        do {
            // Baseline do guard e roots aprovados: erro de banco PROPAGA (nao desliga o guard em silencio).
            let prev = try await db.lastKnownLockCount()
            let approved = try await db.usableApprovedRoots()
            let s = await Task.detached(priority: .userInitiated) { () -> Scan in
                // Disco (catalogo, plugins, scan, hash, lock, backup) fora da main thread. Lock lido UMA vez: origem, hash,
                // evidencia e contagem saem dos mesmos bytes.
                let insp = lock.inspect(previousCount: prev)
                var backupError: String?
                if case .ok = insp.integrity {  // so faz backup de lock VALIDO
                    do { _ = try backup.dailyIfDue([lock.url], validate: LockFile.isValidLock) } catch { backupError = "\(error)" }
                }
                // Configs principais das ferramentas: copia periodica propria (independe do lock).
                let configs = ToolConfig.mainConfigs(home: FileManager.default.homeDirectoryForCurrentUser)
                if !configs.isEmpty {
                    do { _ = try configBackup.dailyIfDue(configs) } catch { backupError = (backupError.map { $0 + "; " } ?? "") + "configs: \(error)" }
                }
                return Scan(scan: SkillScanner.inspect(StandardRoots.all(lock: lock, approved: approved)), lock: insp, backupError: backupError)
            }.value
            guard gen == generation else { return }  // um rescan mais novo ja foi disparado: este resultado e velho
            if let e = s.backupError { try await db.log("error", "backup do lock falhou: \(e)") } // visivel no log, nao silencioso
            // A sequencia decisiva (abortar em root ilegivel; so lock .ok escreve evidencia; lock suspeito usa a ultima evidencia)
            // vive em `Database.applyScan` (core, testada). Aqui so se traduz o resultado em texto.
            let outcome = try await db.applyScan(s.scan, lock: s.lock, shrinkApprovedTo: shrinkApprovedTo)
            // Decisoes do usuario (compat, temas, aprovacoes, evidencia) em JSON, 1x por dia, depois de aplicar o scan. Falha fica no log.
            do { try await db.backupStateIfDue(to: backupAt(StateBackup.backupRoot), file: StateBackup.stateFile) }
            catch { try? await db.log("error", "backup do estado falhou: \(error)") }
            let fresh = try await db.catalog()
            guard gen == generation else { return }  // revalida depois dos awaits: nao publicar estado/pendencia de um scan velho
            switch outcome {
            case .applied(let n):
                // Uma linha por scan no log ciclico (antes so erros entravam e o log parecia quebrado de tao vazio).
                do { try await db.log("info", "scan: \(fresh.count) skills (\(n) caminhos), \(fresh.filter { $0.health != .ok }.count) com problema, \(fresh.filter(\.broken).count) atalhos quebrados" + (s.backupError.map { " — backup falhou: \($0)" } ?? "")) }
                catch { status = "log falhou: \(error)" }
                status = "\(n) skills" + (s.backupError.map { " — BACKUP DO LOCK FALHOU: \($0)" } ?? "")  // sem tela de log ainda: nao esconder
                pending = nil
            case .suspectLock(let why, _):
                status = Self.lockAdvice(why)
                if case .shrunk(_, let to) = why { pending = .acceptLockBaseline(count: to) } else { pending = nil }
            case .aborted: status = "scan abortado (root ilegivel) — mostrando ultimo estado"; return
            }
            items = fresh
            await refreshActions()
            await loadDetail()
        } catch let refused as ScanRefused {
            try? await db.log("error", "scan recusado: \(refused)")
            guard gen == generation else { return }
            switch refused {
            case .empty: status = "scan vazio recusado (deposito vazio ou desmontado?) — mostrando ultimo estado"
            case .shrink(let a, let b): status = "inventario cairia de \(a) para \(b) — mostrando ultimo estado"; pending = .acceptInventoryShrink(from: a, to: b)
            }
        } catch {
            try? await db.log("error", "rescan falhou: \(error)")
            guard gen == generation else { return }
            status = "scan nao aplicado: \(error) — mostrando ultimo estado"
        }
    }

    /// Conselho por tipo de problema: "nao rode npx skills" so faz sentido quando rodar PIORA (lock existe mas e suspeito).
    static func lockAdvice(_ i: LockFile.Integrity) -> String {
        switch i {
        case .missing: "lock do npx skills AUSENTE — o proximo `npx skills add` cria um novo; origens vieram da ultima evidencia"
        case .unreadable: "lock sem permissao de leitura — corrija a permissao antes de rodar npx skills"
        case .oldVersion(let v): "lock em formato antigo (v\(v)): o npx skills vai zera-lo — faca backup antes"
        case .newerVersion(let v): "lock em formato mais novo (v\(v)) que este app entende — atualize o app"
        case .invalid: "LOCK SUSPEITO (corrompido/invalido) — nao rode npx skills; origens da ultima evidencia boa"
        case .shrunk(let a, let b): "lock encolheu de \(a) para \(b) entradas — nao rode npx skills ate revisar"
        case .ok: ""
        }
    }
}
