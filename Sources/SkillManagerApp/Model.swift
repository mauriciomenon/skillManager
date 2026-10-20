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
    var restoringConfigs: BackupRow?                 // folha "Restaurar configs" (diff por arquivo)
    /// Limite de tokens de contexto por ferramenta (0/ausente = sem limite). Preferencia do usuario, gravada no banco.
    var budgetLimits: [String: Int] = [:]
    func setBudgetLimit(_ tool: String, _ limit: Int) {
        budgetLimits[tool] = limit > 0 ? limit : nil
        guard let db, let data = try? JSONEncoder().encode(budgetLimits), let s = String(data: data, encoding: .utf8) else { return }
        Task { do { try await db.set("budget_limits", s) } catch { note("limite de contexto não gravado: \(error)") } }
    }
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

    var items: [CatalogItem] = [] { didSet { itemsVersion &+= 1; itemsGeneration &+= 1 } }   // versao: invalida o cache de `visible`
    /// Igual a `itemsVersion`, mas OBSERVADA: janela que guarda copia da lista (a grade) segue por ela sem comparar 669 itens.
    private(set) var itemsGeneration = 0
    /// Unica porta de entrada do catalogo: aplica o "desligada na config" (Claude/Codex) para a lista, as contagens e a regra.
    func setItems(_ new: [CatalogItem]) { items = ToolConfig.applyingConfigOff(new, refs: configRefs, disabledPluginRoots: disabledPluginRoots) }
    /// Toda lista vinda do BANCO entra por aqui: leitura mais velha que a ja publicada e descartada (P-6: rescan x tema/restricao).
    @ObservationIgnored private var publishedCatalogSeq = 0
    @discardableResult func publish(_ c: (seq: Int, items: [CatalogItem])) -> Bool {
        guard c.seq > publishedCatalogSeq else { return false }
        publishedCatalogSeq = c.seq
        setItems(c.items)
        return true
    }
    func reloadCatalog() async throws { if let db { publish(try await db.stampedCatalog()) } }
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
    /// Um "Desfazer ultimo" em curso: o segundo clique de um duplo clique desfaria TAMBEM a leva anterior (P-17).
    var undoing = false
    var proposal: Proposal?
    /// Grupo de itens alvo de uma folha (restricao, tema, restaurar em lote): vale para 1 ou para a selecao inteira.
    struct ItemGroup: Identifiable { let id = UUID(); let items: [CatalogItem] }
    var editingRestriction: ItemGroup?
    var editingTheme: ItemGroup?
    var activeUI: UIKind = .classic                  // interface na frente: as folhas compartilhadas abrem so nela
    var centralRequest: UUID?                        // pedido de abrir a janela Central (teste); a ContentView abre
    var comparing: ItemGroup?                        // folha "Comparar copias" (2 itens: mesmo nome, conteudo diferente)
    var gone: [GoneExposure] = []                    // skills que sairam de uma ferramenta desde o ultimo scan (fora do app): o usuario decide
    var gridItems: ItemGroup? {                       // grade global skill x ferramenta (linhas = lista atual ou selecao)
        // pedido sem linhas (filtro vazio, ferramenta sem skills): nao abre janela vazia (que pulava para a classica) -- avisa
        didSet { if let g = gridItems, g.items.isEmpty { gridItems = nil; status = "nada para mostrar na grade: nenhuma skill nesta lista ou filtro" } }
    }
    var editingTools: ItemGroup?                     // folha "Ferramentas desta skill" (ligar/desligar por atalho)
    var openDoc: ItemGroup?                        // folha do SKILL.md: ler o arquivo e corrigir description/name
    var copyToLink: CopyToLinkBox?                   // folha "trocar copias identicas por atalho"
    /// Copias identicas globais fora da pasta global (o que "trocar por atalho" pegaria); atualizado em `refreshActions`.
    var identicalCopies = 0
    /// Limites de nome/descricao em uso (do banco; padrao Agent Skills). Os editores validam com estes.
    var lint = Lint()
    /// Skill (key) com rascunho NAO salvo no Editor da interface nova (so ha um editor). A folha SKILL.md avisa antes de gravar por cima.
    /// Rascunhos NAO salvos do Editor (interface nova), por caminho da skill. Ficam no modelo, nao na view: trocar de skill, de aba ou
    /// fechar a janela nao perde mais o texto (antes a view recriada zerava o rascunho sem avisar -- caca de 15/10).
    struct EditorDraft: Equatable { var text: String; var original: String }
    /// O que o ultimo rescan escreveu na barra: distingue "mensagem de acao" (fica) de "resultado de scan antigo" (sai).
    var lastScanStatus = ""
    var editorDrafts: [String: EditorDraft] = [:]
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
    var detailID: String?   // a que skill o `detail` (ou o carregamento em curso) pertence
    var paletteName: String? = nil          // nil = visual nativo do macOS
    var status = "pronto"
    var scanning = false
    var scansApplied = 0   // sobe a cada scan aplicado: quem mostra detalhes por conta propria recarrega por ele
    @ObservationIgnored private var opening = false   // start() abrindo o banco (ver start)
    private(set) var db: Database?   // leitura liberada para as extensoes do Model em outros arquivos (GridSheet); so o Model atribui
    /// Fila UNICA (fora da main thread) de edicoes de config de ferramenta: settings.json/config.toml nunca editados ao mesmo tempo.
    @ObservationIgnored let configWriter = ConfigWriter()
    var databaseForCLI: Database? { db }
    private var generation = 0   // descarta resultado de scan antigo quando dois rescans se sobrepoem

    var skin: Skin { Skin(palette: paletteName.map(Palette.named)) }
    /// A skill do painel de detalhe: so existe com EXATAMENTE uma selecionada (com varias, o painel mostra as acoes em massa).
    var selected: CatalogItem? { selection.count == 1 ? items.first { $0.id == selection.first } : nil }
    /// Selecao presa ao que esta VISIVEL: um filtro novo nunca deixa uma acao em massa agir sobre itens que o usuario nao esta vendo.
    var selectedItems: [CatalogItem] { selection.isEmpty ? [] : visible.filter { selection.contains($0.id) } }   // vazio: nao refiltra a lista

    func selectAllVisible() { selection = Set(visible.map(\.id)) }
    func clearSelection() { selection = [] }
    func invertSelection() { selection = Set(visible.map(\.id)).subtracting(selection) }
    /// "Abrir a ferramenta"/"Selecionar as N" vindos de tela compartilhada vao para a interface que pediu: a classica seleciona/abre a
    /// pagina; a nova (sem selecao multipla nem pagina por ferramenta) abre a GRADE com essas skills (lote com aprovacao la).
    func show(_ items: [CatalogItem], ui: UIKind) { ui == .classic ? (selection = Set(items.map(\.id))) : (gridItems = ItemGroup(items: items)) }
    func showTool(_ tool: String, ui: UIKind) {
        ui == .classic ? (sidebar = .filter(.tool(tool))) : (gridItems = ItemGroup(items: items.filter { $0.harnesses.contains(tool) }))
    }
    func clearFilters() { criteria = CatalogCriteria(); query = ""; sidebar = .filter(.all) }

    /// Decisao que so o usuario pode tomar (nunca automatica): o app mostra o motivo e pede confirmacao.
    /// A aprovacao fica presa ao NUMERO que o usuario viu: se o disco mudou e o resultado e outro, o app pergunta de novo.
    enum Pending: Equatable, Sendable {
        case acceptLockBaseline(count: Int)             // lock encolheu >50% (ou esvaziou): foi de proposito?
        case acceptInventoryShrink(from: Int, to: Int)  // inventario cairia >50%: foi de proposito?
        case acceptEmptyDepot(from: Int)                // pasta global (ou o inventario) ficou vazia: foi de proposito?
        var message: String {
            switch self {
            case .acceptLockBaseline(let n): "O lock do npx skills agora tem \(n) entradas (antes tinha bem mais). Aceitar como novo normal?"
            case .acceptInventoryShrink(let a, let b): "O inventario cairia de \(a) para \(b) skills. Aceitar a reducao?"
            case .acceptEmptyDepot(let a): "A pasta global ficou vazia (o app tinha \(a) skills). Se foi de propósito (desinstalou a última), aceite. Se a pasta foi desmontada ou apagada por engano, NÃO aceite: restaure primeiro."
            }
        }
    }
    var pending: Pending?
    /// O encolhimento pendente veio de um scan em que o usuario JA aceitou a pasta global vazia: o segundo aceite leva o primeiro junto
    /// (senao o scan voltava a ser recusado por "vazio" e o usuario ficava num laco).
    private var shrinkFollowsEmptyAccept = false
    var configReadGen = 0   // leituras das configs em voo: so a mais nova publica (uma antiga nao sobrescreve o estado de uma acao nova)
    private var shrinkEarlier: Int?   // numero ja aprovado no passo anterior da cadeia (total e deposito: dois guards, dois aceites)

    // MARK: Derivados (puros, baratos: a lista e de poucos milhares)
    /// Lista do meio. CACHEADA: so refiltra/reordena quando muda alguma entrada (antes: a cada leitura, varias vezes por desenho).
    /// Ler as entradas aqui mantem o rastreio do SwiftUI; `itemsVersion` evita comparar as 669 skills.
    var visible: [CatalogItem] {
        let key = VisibleKey(items: itemsVersion, count: items.count, filter: filter, criteria: criteria, columns: columnFilters, query: query,
                             regex: useRegex, fuzz: fuzziness, body: bodyHits, sort: sortOrder)
        if let c = visibleCache, c.key == key { return c.value }
        let v = computeVisible()
        visibleCache = (key, v)
        return v
    }
    struct VisibleKey: Equatable {
        let items: Int, count: Int, filter: CatalogFilter, criteria: CatalogCriteria, columns: [ColumnFilter], query: String
        let regex: Bool, fuzz: Double, body: Set<String>, sort: [KeyPathComparator<CatalogItem>]
    }
    @ObservationIgnored private var visibleCache: (key: VisibleKey, value: [CatalogItem])?
    @ObservationIgnored private(set) var itemsVersion = 0
    private func computeVisible() -> [CatalogItem] {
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
    /// Perdidas do deposito (com prova). As que so tem pasta real numa ferramenta (`outsideDepot`) ficam em `outsideDepotNames`.
    var lostNames: [String] {
        Set(lost.filter { !$0.value.allSatisfy(\.outsideDepot) }.keys).union(items.filter { $0.broken && $0.origin != nil }.map(\.dir)).sorted()
    }
    /// Instaladas pelo `skills` direto numa ferramenta (destino unico): nao sao perdidas; copiar para o deposito so por clique.
    var outsideDepotNames: [String] { lost.filter { $0.value.allSatisfy(\.outsideDepot) }.keys.sorted() }
    func origin(ofLost name: String) -> String? { items.first { $0.broken && $0.dir == name }?.origin }
    /// Contagens da barra lateral e lista de ferramentas: CACHEADAS por versao da lista (a barra tem ~90 linhas e redesenha a cada
    /// selecao; antes cada linha varria as 669 skills).
    func count(_ f: CatalogFilter) -> Int {
        let v = itemsVersion + items.count * 0   // le `items` (rastreio do SwiftUI) sem custo
        if countCache.version != v { countCache = (v, [:]) }
        if let n = countCache.counts[f] { return n }
        let n = items.lazy.filter { f.matches($0) }.count
        countCache.counts[f] = n
        return n
    }
    @ObservationIgnored private var countCache: (version: Int, counts: [CatalogFilter: Int]) = (-1, [:])
    var tools: [String] {
        let v = itemsVersion + items.count * 0
        if toolsCache.version != v { toolsCache = (v, Array(Set(items.flatMap(\.harnesses))).sorted()) }
        return toolsCache.tools
    }
    @ObservationIgnored private var toolsCache: (version: Int, tools: [String]) = (-1, [])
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
            case .acceptInventoryShrink(_, let to): await rescan(shrinkApprovedTo: to, shrinkApprovedAlso: shrinkEarlier, acceptEmpty: shrinkFollowsEmptyAccept)
            case .acceptEmptyDepot: await rescan(acceptEmpty: true)
            }
            await logSafely("info", "usuario aceitou: \(p)")
        } catch { status = "erro: \(error)" }
    }

    /// O que a ULTIMA leva desligou na config (para o "Desfazer ultimo" religar). Gravado no banco a cada mudanca e lido no
    /// `start()`: fechar o app nao perde mais o desfazer da config.
    var lastConfigBatch = ConfigBatch() { didSet { if lastConfigBatch != oldValue { persistConfigBatch() } } }
    var lastBatchCodexOff: Set<String> { get { lastConfigBatch.codex } set { lastConfigBatch.codex = newValue; if newValue.isEmpty { lastConfigBatch.codexFiles = nil } } }
    var lastBatchConfigOnly: Bool { get { lastConfigBatch.configOnly } set { lastConfigBatch.configOnly = newValue } }
    private func persistConfigBatch() {
        guard let db else { return }
        let s: String
        do { s = String(decoding: try JSONEncoder().encode(lastConfigBatch), as: UTF8.self) }
        catch { note("desfazer da config não gravado: \(error)"); return }
        Task { do { try await db.set("last_config_batch", s) } catch { note("desfazer da config não gravado: \(error)") } }
    }
    func loadConfigBatch() async {
        guard let db else { return }
        do {
            guard let s = try await db.setting("last_config_batch"), !s.isEmpty else { return }
            lastConfigBatch = try JSONDecoder().decode(ConfigBatch.self, from: Data(s.utf8))
        } catch { note("desfazer da config ilegível (ignorado): \(error)") }
    }
    var configRefs: [ConfigRef] = []
    var disabledPluginRoots: [String] = []           // pastas dos plugins desligados em enabledPlugins (skills deles: Claude nao carrega)
    var configRefsError: String?
    var jsonConfigErrors: [String: String] = [:]     // familia JSON -> por que nao deu para ler (ex.: JSONC); as outras seguem
    var reviewingConfig: String?                     // ferramenta cuja folha de entradas esta aberta
    var claudePlugins: [(id: String, enabled: Bool)] = []
    var editingPlugins = false
    var multiRemoval: ItemGroup?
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
                try await reloadCatalog()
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
                try await reloadCatalog()
                status = (t?.isEmpty ?? true) ? "tema removido de \(group.count)" : "tema “\(t!)” em \(group.count) skill(s)"
            } catch { status = "tema não salvo: \(error)" }
        }
    }

    func restore(_ c: RestoreCandidate, confirmedUnverified: Bool = false) {
        guard let db else { return }
        restoring = nil
        lastConfigBatch = ConfigBatch()
        Task {
            do {
                let dest = try await db.restore(c, depot: LockFile.standard().skillsDir, allowUnverified: confirmedUnverified)
                status = "“\(c.name)” restaurada em \(dest.path)"
                await rescanAfterAction()
            } catch let h as HistoryNotRecorded {
                status = "\(h)"; await rescanAfterAction()      // a acao aconteceu: a lista tem de refletir
            } catch { status = "restauração recusada: \(error)" }
        }
    }

    /// Estado que depende do banco e nao do scan: ha o que desfazer? o que o deposito perdeu?
    func refreshActions() async {
        guard let db else { return }
        actionRefreshes += 1
        // Erro de banco/disco aparece na barra de estado; o valor anterior fica (erro nunca vira "nada a desfazer/restaurar").
        var failed: [String] = []
        func note(_ what: String, _ e: Error) { failed.append("\(what): \(e)") }
        do { let links = try await db.lastLinkBatch(), trash = try await db.lastTrashBatch(); canUndo = !links.isEmpty || !trash.isEmpty } catch { note("desfazer", error) }
        do { lost = try await db.restoreCandidates() } catch { note("restauração", error) }
        do { identicalCopies = try await db.copyToLinkPlan().entries.count } catch { note("cópias idênticas", error) }
        do { suggestions = try await db.suggestions() } catch { note("sugestões", error) }
        do { let p = try await db.lockRebuildPlan(); rebuildPlan = (p?.isEmpty ?? true) ? nil : p } catch { note("reconstruir lock", error) }
        do { let r = try await db.rootProposals(); proposedFolders = r.proposed; approvedFolders = r.approved } catch { note("pastas", error) }
        do { recoveries = try await db.recoveries(limit: 500) } catch { note("histórico", error) }
        do { gone = try await db.goneExposures() } catch { note("skills que saíram de ferramentas", error) }
        do { logRows = try await db.recentLog(300) } catch { note("log", error) }
        if !failed.isEmpty { self.note("não foi possível ler: " + failed.joined(separator: "; ")) }   // acrescenta: nao apaga o aviso da acao
        await refreshBackups()
    }

    /// Aplica SO as entradas que o usuario marcou no diff; o core revalida contra o disco e recusa se algo mudou.
    func applyRebuild(_ plan: LockRebuildPlan, names: Set<String>) {
        guard let db else { return }
        rebuilding = nil
        guard !running else { status = "o `skills` está rodando e escreve o lock: reconstrua depois que ele terminar"; return }
        var p = plan; p.add = plan.add.filter { names.contains($0.name) }
        guard !p.add.isEmpty else { return }
        Task {
            do {
                let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
                let added = try await db.applyLockRebuild(p, backup: backup)
                status = "lock reconstruído: \(added.count) entrada(s) acrescentada(s)"
                await rescanAfterAction(); await refreshBackups()
            } catch { status = "reconstrução recusada: \(error)" }
        }
    }

    var backupIntervalHours = 24       // 1...24: "no minimo diario"
    var backupKeep = 30                // 1...365 copias por pasta de backup
    var historyTab = 0                 // Acoes / Log / Backups / Evolucao (no modelo: o menu "Ver log" abre direto na aba)
    var stats: [StatPoint] = []
    /// Uma vez por processo: reabrir a janela classica roda o `.task` de novo, e um segundo `Database` (numeracao do catalogo do
    /// zero) faria `publish` recusar toda leitura nova.
    func start() async {
        // `opening`: a abertura agora espera (fora da main thread) e as duas janelas chamam start(); sem a trava as duas passavam
        // pelo `guard` durante a espera e abriam dois bancos
        guard db == nil, !opening else { return }
        opening = true
        defer { opening = false }
        do {
            // abrir + migrar pode esperar o busy_timeout (5 s) se outro processo segura o banco: nunca na main thread (Codex 14 / pi 4)
            let path = StateBackup.databaseURL.path
            let db = try await Task.detached { try Database(path: path) }.value
            self.db = db
            if let p = try await db.setting("palette"), !p.isEmpty { paletteName = p }
            if let h = try await db.setting("backup_interval_hours").flatMap(Int.init) { backupIntervalHours = min(24, max(1, h)) }
            if let k = try await db.setting("backup_keep").flatMap(Int.init) { backupKeep = min(365, max(1, k)) }
            do { lint = try await db.lintRules() } catch { note("regras de nome/descrição inválidas no banco, usando o padrão: \(error)") }
            do { savedViews = try await db.savedViews() } catch { status = "visões salvas ilegíveis (não foram apagadas): \(error)" }
            try await reloadCatalog()  // ultimo estado conhecido aparece ANTES do scan e sobrevive a scan abortado
            await loadConfigBatch()           // desfazer da config sobrevive a fechar o app
            do {
                if let s = try await db.setting("budget_limits"), !s.isEmpty { budgetLimits = try JSONDecoder().decode([String: Int].self, from: Data(s.utf8)) }
            } catch { note("limites de contexto ilegíveis (ignorados): \(error)") }
            await refreshActions()
            Task { await discoverLaunchers() }     // roda `--version` dos binarios: fora do caminho do scan
            Task { await detectTools() }           // quem gerencia cada ferramenta (brew/npm/app...)
            let applied = scansApplied
            await rescan()
            // o scan aplicado ja rele as configs; aqui e para o scan recusado/abortado na abertura nao deixar tudo "ligado"
            if scansApplied == applied { await loadConfigRefs() }
        } catch { db = nil; status = "erro: \(error)" }   // sem isso o `guard db == nil` impediria tentar de novo
    }

    @ObservationIgnored private var actionRefreshes = 0
    /// Depois de uma acao: reescaneia e atualiza as acoes UMA vez. O scan que deu certo ja chama refreshActions (antes as ~8
    /// consultas, a verificacao de todos os backups e os hashes do lock rodavam 2x por clique -- revisao 11); scan abortado ou
    /// recusado nao chama, entao aqui sim.
    func rescanAfterAction() async {
        let before = actionRefreshes
        await rescan()
        if actionRefreshes == before { await refreshActions() }
    }

    func rescan(shrinkApprovedTo: Int? = nil, shrinkApprovedAlso: Int? = nil, acceptEmpty: Bool = false) async {
        guard let db else { return }
        generation += 1   // `pending` so e limpo quando chega um NOVO veredito (um scan abortado nao faz a decisao sumir)
        let gen = generation
        // Mensagem da ACAO que pediu o rescan ("2 recusados", "sumiram depois do update"...) fica: o scan acrescenta, nao apaga
        // (antes o resultado parcial sumia atras de "escaneando…" e "669 skills" -- caca de 15/10)
        // `note()` acrescenta a acao DEPOIS do status do scan anterior ("lock AUSENTE · 1 cópia trocada"): so a acao e carregada,
        // senao o aviso do scan aparecia duas vezes (tela de 16/10)
        let own = !lastScanStatus.isEmpty && status.hasPrefix(lastScanStatus + " · ") ? String(status.dropFirst(lastScanStatus.count + 3)) : status
        let carried = own.isEmpty || own == lastScanStatus || own == "escaneando…" || own == "pronto" ? nil : own
        status = carried ?? "escaneando…"; scanning = true
        defer {
            if gen == generation {
                scanning = false
                if let c = carried, status != c, !status.hasPrefix(c) { status = c + " · " + status }
                lastScanStatus = status
            }
        }
        let lock = LockFile.standard()
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        let configBackup = backupAt(StateBackup.appSupport.appendingPathComponent("tool-configs"))
        struct Scan: Sendable { var scan: SkillScanner.Result; var lock: LockFile.Inspection; var backupError: String? }
        do {
            // Baseline do guard e roots aprovados: erro de banco PROPAGA (nao desliga o guard em silencio).
            let prev = try await db.lastKnownLockCount()
            // regras do usuario (nome/descricao); gravadas invalidas = padrao + aviso (nunca escondido)
            let rules: Lint
            do { rules = try await db.lintRules() } catch { rules = Lint(); note("regras de nome/descrição inválidas no banco, usando o padrão: \(error)") }
            lint = rules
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
                return Scan(scan: SkillScanner.inspect(StandardRoots.all(lock: lock, approved: approved, neverSawLock: prev == nil), lint: rules), lock: insp, backupError: backupError)
            }.value
            guard gen == generation else { return }  // um rescan mais novo ja foi disparado: este resultado e velho
            if let e = s.backupError { try await db.log("error", "backup do lock falhou: \(e)") } // visivel no log, nao silencioso
            // A sequencia decisiva (abortar em root ilegivel; so lock .ok escreve evidencia; lock suspeito usa a ultima evidencia)
            // vive em `Database.applyScan` (core, testada). Aqui so se traduz o resultado em texto.
            let outcome = try await db.applyScan(s.scan, lock: s.lock, shrinkApprovedTo: shrinkApprovedTo, shrinkApprovedAlso: shrinkApprovedAlso, acceptEmpty: acceptEmpty)
            // Decisoes do usuario (compat, temas, aprovacoes, evidencia) em JSON, 1x por dia, depois de aplicar o scan. Falha fica no log.
            do { try await db.backupStateIfDue(to: backupAt(StateBackup.backupRoot), file: StateBackup.stateFile) }
            catch { await logSafely("error", "backup do estado falhou: \(error)") }
            let stamped = try await db.stampedCatalog(), fresh = stamped.items
            guard gen == generation else { return }  // revalida depois dos awaits: nao publicar estado/pendencia de um scan velho
            switch outcome {
            case .applied(let n):
                // Uma linha por scan no log ciclico (antes so erros entravam e o log parecia quebrado de tao vazio).
                var logFailed = ""
                do { try await db.log("info", "scan: \(fresh.count) skills (\(n) caminhos), \(fresh.filter { $0.health != .ok }.count) com problema, \(fresh.filter(\.broken).count) atalhos quebrados" + (s.backupError.map { " — backup falhou: \($0)" } ?? "")) }
                catch { logFailed = " — log falhou: \(error)" }   // antes era sobrescrito logo abaixo
                status = "\(n) skills" + (s.backupError.map { " — BACKUP DO LOCK FALHOU: \($0)" } ?? "") + logFailed  // sem tela de log ainda: nao esconder
                pending = nil
            case .suspectLock(let why, _):
                status = Self.lockAdvice(why)
                if case .shrunk(_, let to) = why { pending = .acceptLockBaseline(count: to) } else { pending = nil }
            case .aborted(let paths):
                let shown = paths.prefix(3).joined(separator: ", ") + (paths.count > 3 ? " e mais \(paths.count - 3)" : "")
                status = "scan abortado: pasta ilegível ou atalho quebrado (disco desmontado?): \(shown) — mostrando o último estado"; return
            }
            publish(stamped)   // leitura mais velha que uma ja publicada (tema gravado durante o scan) e descartada
            // configs relidas A CADA scan (depois da lista: quem enxerga o que vem dela). Antes so a abertura e as acoes reliam:
            // ligar/desligar direto no settings.json ficava com o estado velho ate a proxima acao (revisao 11, P-17).
            await loadConfigRefs()
            guard gen == generation else { return }
            scansApplied += 1   // detalhe da interface nova recarrega com a MESMA selecao (a classica recarrega logo abaixo)
            await refreshActions()
            await loadDetail()
        } catch let refused as ScanRefused {
            // log ANTES do guard: scan ultrapassado por outro tambem fica registrado (evidencia de deposito vazio/desmontado)
            do { try await db.log("error", "scan recusado: \(refused)") } catch { NSLog("SkillManager: log falhou (%@): scan recusado", "\(error)") }
            guard gen == generation else { return }
            switch refused {
            case .empty: status = "scan vazio recusado (deposito vazio ou desmontado?) — mostrando ultimo estado"; pending = .acceptEmptyDepot(from: items.count)
            case .shrink(let a, let b):
                status = "inventario cairia de \(a) para \(b) — mostrando ultimo estado"; pending = .acceptInventoryShrink(from: a, to: b)
                shrinkFollowsEmptyAccept = acceptEmpty; shrinkEarlier = shrinkApprovedTo
            }
        } catch {
            do { try await db.log("error", "rescan falhou: \(error)") } catch let e { NSLog("SkillManager: log falhou (%@): rescan", "\(e)") }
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
