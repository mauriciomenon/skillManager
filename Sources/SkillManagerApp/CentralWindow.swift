import SwiftUI
import SkillCore

/// INTERFACE NOVA do app (a classica continua disponivel; desenho aprovado em 13/10): gestao global num lugar so, numa janela propria (⇧⌘C). Reaproveita as telas que
/// ja existem SEM muda-las (Problemas por tipo, Plugins, exportar/importar, backups, grade) e traz o editor NOVO do SKILL.md.
/// As 3 colunas, a barra lateral e as folhas antigas continuam iguais.
struct CentralWindow: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    @Environment(\.openWindow) private var openWindow
    @SceneStorage("central.tab") private var tab = "skills"
    @State private var picked: CatalogItem.ID?        // selecao PROPRIA da interface nova (a classica tem a dela)

    var body: some View {
        VStack(spacing: 0) {
            // grade sempre a um clique (pedido do usuario): todas as skills; filtrar e selecionar em lote dentro dela
            HStack {
                Spacer()
                Button { model.installing = true } label: { Label("Instalar skill…", systemImage: "square.and.arrow.down") }
                    .disabled(model.running).help("Instala pelo CLI skills (dono/repositório); o comando aparece antes de rodar")
                Button { model.gridItems = Model.ItemGroup(items: model.items) } label: { Label("Grade skills × ferramentas", systemImage: "square.grid.3x3") }
                    .disabled(model.items.isEmpty).help("Abre a grade com todas as skills (⇧⌘T)")
            }.controlSize(.small).padding(.horizontal, 12).padding(.top, 8)
            TabView(selection: $tab) {
                NewSkillsTab(model: model, picked: $picked, openEditor: { tab = "editor" }).tabItem { Text("Skills") }.tag("skills")
                // Saude: sugestoes (proposta de atalhos com aprovacao) + problemas por tipo, num lugar so
                VStack(spacing: 0) { LintRulesBar(model: model); IdenticalCopiesBar(model: model); SuggestionsBanner(model: model); ProblemsPanel(model: model, source: model.items, ui: .new) }.tabItem { Text("Saúde") }.tag("saude")
                tools.tabItem { Text("Ferramentas") }.tag("ferramentas")
                PluginsSheet(model: model, inTab: true).tabItem { Text("Plugins") }.tag("plugins")
                VStack(spacing: 0) { AppTrashView(model: model); Divider(); RecoveryView(model: model) }.tabItem { Text("Recuperação") }.tag("recuperacao")
                NewUpdatesTab(model: model).tabItem { Text("Atualizações") }.tag("atualizacoes")
                FoldersView(model: model, statusBar: false).tabItem { Text("Pastas e projetos") }.tag("pastas")
                inventory.tabItem { Text("Inventário") }.tag("inventario")
                VStack(spacing: 0) { backups; HistoryView(model: model, statusBar: false) }.tabItem { Text("Histórico e backups") }.tag("backups")
                editor.tabItem { Text("Editor") }.tag("editor")
            }
            .padding(12)
            StatusBar(model: model, ownFilter: false)   // mensagens das acoes; contagem sem o filtro da classica
        }
        .frame(minWidth: 980, minHeight: 640)
        .modifier(ModelSheets(model: model, ui: .new))   // mesmas folhas da classica, abertas AQUI quando esta e a janela ativa
        // a grade tambem abre a partir daqui (antes so a janela classica abria: com ela fechada, "Na grade…" nao fazia nada)
        .onChange(of: model.gridItems?.id) { _, id in if id != nil { openWindow(id: "grid") } }
        .onDisappear { model.editorDraftKey = nil }   // janela fechada: o rascunho do Editor foi junto (troca de aba nao dispara isto)
        // o macOS pode restaurar SO esta janela: sem isto o app ficava com 0 skills e sem scan (start e idempotente)
        .task { await model.start() }
    }

    // MARK: Ferramentas
    private var tools: some View { NewToolsTab(model: model) }
}

/// Aba Ferramentas da interface nova: uma linha por ferramenta. View PROPRIA (nao recalcula quando a selecao da aba Skills muda) e
/// contagens numa unica passada pelas skills (antes: 70 ferramentas x 669 skills x 3 varreduras a cada desenho -> selecao lenta).
struct NewToolsTab: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    private struct ToolRow: Identifiable { var id: String { tool }; let tool: String, active: Int, off: Int, tokens: Int, limit: Int }

    private var rows: [ToolRow] {
        var active: [String: Int] = [:], off: [String: Int] = [:], tokens: [String: Int] = [:]
        for i in model.items {
            let t = i.broken ? 0 : Budget.tokens(name: i.name, description: i.description)
            for h in i.activeHarnesses { active[h, default: 0] += 1; if !i.broken { tokens[h, default: 0] += t } }
            for h in i.configOff { off[h, default: 0] += 1 }
        }
        return model.tools.map { ToolRow(tool: $0, active: active[$0] ?? 0, off: off[$0] ?? 0, tokens: tokens[$0] ?? 0, limit: model.budgetLimits[$0] ?? 0) }
    }

    var body: some View {
        let rows = rows
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(rows.count) ferramentas").font(.headline)
                Spacer()
                Button("Abrir a grade skills × ferramentas") { model.gridItems = Model.ItemGroup(items: model.items) }
            }
            Table(rows, columns: {
                TableColumn("Ferramenta") { r in Text(r.tool) }
                TableColumn("Carrega") { r in Text("\(r.active)").monospacedDigit() }.width(70)
                TableColumn("Desligadas na config") { r in Text(r.off == 0 ? "—" : "\(r.off)").monospacedDigit() }.width(140)
                TableColumn("Tokens por sessão") { r in
                    Text("~\(r.tokens)" + (r.limit > 0 ? " / \(r.limit)" : "")).monospacedDigit().foregroundStyle(r.limit > 0 && r.tokens > r.limit ? skin.bad : skin.fg)
                }.width(150)
                TableColumn("") { r in Button("Na grade…") { model.showTool(r.tool, ui: .new) }.controlSize(.small) }.width(110)
            })
        }.padding(8)
    }
}

extension CentralWindow {
    // MARK: Inventario (as mesmas acoes do menu Skills)
    private var inventory: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Inventário").font(.headline)
            Text("\(model.items.count) skills × \(model.tools.count) ferramentas. O conteúdo das skills não vai junto: vive no upstream (lock) e na pasta global.")
                .font(.callout).foregroundStyle(skin.muted)
            HStack {
                Text("Exportar a lista inteira:")
                ForEach(GridExport.Format.allCases, id: \.self) { f in Button(f.rawValue.uppercased() + "…") { model.exportFullList(f) } }
            }
            HStack {
                Button("Exportar decisões (outra máquina)…") { model.exportDecisions() }
                Button("Importar decisões…") { model.importDecisions() }
            }
            Text("Decisões = restrições, temas, favoritas, protegidas, aprovações e exclusões. Importar só acrescenta o que falta.").font(.caption).foregroundStyle(skin.muted)
            Spacer()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Backups: resumo e atalho para a tela completa (que continua onde esta)
    private var backups: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Backups").font(.headline)
            ForEach(["lock", "configs", "estado"], id: \.self) { k in
                let rows = model.backupRows.filter { $0.kind == k }
                HStack {
                    Text(k == "lock" ? "Lock" : k == "configs" ? "Configs das ferramentas" : "Estado (decisões)").frame(width: 200, alignment: .leading)
                    Text("\(rows.count) cópia(s)").monospacedDigit()
                    if let last = rows.map(\.date).max() { Text("última: \(last.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(skin.muted) }
                    if k == "configs", let r = rows.max(by: { $0.date < $1.date }) {
                        Button("Restaurar a última…") { model.restoringConfigs = r }.controlSize(.small)
                            .disabled(r.verification.manifestCorrupt || (r.verification.hasManifest && !r.verification.isOK))   // igual a tela classica
                    }
                }
            }
            Text("Abaixo: ações, log, todos os backups e a evolução (a mesma tela da interface clássica).").font(.caption).foregroundStyle(skin.muted)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Editor do SKILL.md: a skill escolhida na aba Skills (se nenhuma, a selecionada na interface classica)
    @ViewBuilder private var editor: some View {
        let mine = picked.flatMap { id in model.items.first { $0.id == id } }
        let classic = model.selectedItems.count == 1 ? model.selectedItems.first : nil
        if let i = mine ?? classic, !i.broken {
            SkillEditorSheet(model: model, item: i).id(i.id)
        } else {
            ContentUnavailableView("Escolha uma skill na aba Skills", systemImage: "doc.text",
                                   description: Text("O editor abre aqui o SKILL.md dela. A janela da interface clássica continua disponível."))
                .onAppear { model.editorDraftKey = nil }   // sem editor = rascunho descartado
        }
    }
}
