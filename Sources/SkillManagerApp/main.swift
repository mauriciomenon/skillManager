import SwiftUI
import SkillCore

struct ContentView: View {
    @Bindable var model: Model
    @State private var columns = NavigationSplitViewVisibility.all
    /// Painel da skill EMBAIXO da lista (como o terminal numa IDE). A barra da esquerda nao muda. Preferencia de tela.
    @AppStorage("detailAtBottom") private var detailAtBottom = false

    var body: some View {
        Group {
            if detailAtBottom {
                NavigationSplitView(columnVisibility: $columns) {
                    SidebarView(model: model)
                } detail: {
                    VSplitView {
                        SkillList(model: model).frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
                        DetailView(model: model, wide: true).frame(maxWidth: .infinity, minHeight: 180, idealHeight: 340, maxHeight: .infinity)
                    }
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    SidebarView(model: model)
                } content: {
                    SkillList(model: model)
                } detail: {
                    DetailView(model: model)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button { detailAtBottom.toggle() } label: {
                    Label(detailAtBottom ? "Painel à direita" : "Painel embaixo", systemImage: detailAtBottom ? "rectangle.righthalf.inset.filled" : "rectangle.bottomhalf.inset.filled")
                }.help(detailAtBottom ? "Voltar o painel da skill para a direita" : "Painel da skill embaixo da lista, como o terminal de uma IDE")
            }
            ToolbarItem {
                Menu {
                    Button("Instalar skill…") { model.installing = true }
                    Button("Atualizar todas as skills do lock…") { model.updateSkills([]) }
                } label: { Label("Skills CLI", systemImage: "square.and.arrow.down") }
                    .help("Instalar e atualizar: o app delega ao CLI `skills`").disabled(model.running)
            }
            ToolbarItem {
                Button { Task { await model.rescan() } } label: { Label("Reescanear", systemImage: "arrow.clockwise") }
                    .disabled(model.scanning).help("Reescanear o disco")
            }
            ToolbarItem {
                Menu {
                    Button { model.setPalette(nil) } label: { Label("Nativo (sistema)", systemImage: model.paletteName == nil ? "checkmark" : "") }
                    Divider()
                    ForEach(Palette.all) { p in
                        Button { model.setPalette(p.name) } label: { Label(p.name, systemImage: model.paletteName == p.name ? "checkmark" : "") }
                    }
                } label: { Label("Tema", systemImage: "paintpalette") }.help("Tema de cores")
            }
        }
        .sheet(item: $model.proposal) { ProposalSheet(model: model, proposal: $0) }
        .sheet(item: $model.editingRestriction) { RestrictionSheet(model: model, group: $0.items) }
        .sheet(item: $model.editingTheme) { ThemeSheet(model: model, group: $0.items) }
        .sheet(item: $model.editingTools) { g in if let i = g.items.first { ToolLinksSheet(model: model, item: i) } }
        .sheet(isPresented: Binding(get: { model.reviewingConfig != nil }, set: { if !$0 { model.reviewingConfig = nil } })) { if let t = model.reviewingConfig { ConfigRefsSheet(model: model, tool: t) } }
        .sheet(item: $model.multiRemoval) { MultiToolRemovalSheet(model: model, items: $0.items) }
        .sheet(item: $model.openDoc) { g in if let i = g.items.first { SkillDocSheet(model: model, item: i) } }
        .sheet(item: $model.rebuilding) { RebuildSheet(model: model, plan: $0.plan) }
        .sheet(item: $model.removingFromTool) { ToolRemovalSheet(model: model, plan: $0.plan, scoped: $0.scoped) }
        .sheet(item: $model.cliPlan) { CLIPlanSheet(model: model, plan: $0) }
        .sheet(item: $model.cliReport) { CLIReportSheet(report: $0) }
        .sheet(isPresented: $model.installing) { InstallSheet(model: model) }
        .confirmationDialog("Restaurar cópias verificadas?", isPresented: Binding(get: { model.confirmingRestore != nil }, set: { if !$0 { model.confirmingRestore = nil } }),
                            titleVisibility: .visible, presenting: model.confirmingRestore) { g in
            Button("Restaurar \(g.items.count)") { model.restoreVerified(g.items) }
            Button("Cancelar", role: .cancel) { model.confirmingRestore = nil }
        } message: { g in Text("Copia, de uma pasta que bate com o hash do lock, \(g.items.count) skill(s) para a pasta global. Nunca sobrescreve.") }
        .confirmationDialog("Restaurar uma cópia que não confere com o lock?", isPresented: Binding(get: { model.restoring != nil }, set: { if !$0 { model.restoring = nil } }),
                            titleVisibility: .visible, presenting: model.restoring) { c in
            Button("Restaurar mesmo assim", role: .destructive) { model.restore(c, confirmedUnverified: true) }
            Button("Cancelar", role: .cancel) { model.restoring = nil }
        } message: { c in Text("Copia \(c.source) para a pasta global como “\(c.name)”. O conteúdo pode ser de outra versão.") }
        .modifier(Themed(skin: model.skin))
        .frame(minWidth: 1120, minHeight: 640)
        .task { await model.start() }
    }
}

@main struct SkillManagerApp: App {
    @State private var model = Model()
    var body: some Scene {
        WindowGroup("Skill Manager") { ContentView(model: model) }.defaultSize(width: 1480, height: 860)
            .commands {
                CommandMenu("Skills") {
                    Button("Ver log") { model.showLog() }.keyboardShortcut("l", modifiers: [.command, .shift])
                    Button("Gráficos de evolução") { model.sidebar = .history; model.historyTab = 3 }.keyboardShortcut("g", modifiers: [.command, .shift])
                    Button("Backups") { model.sidebar = .history; model.historyTab = 2 }
                    Divider()
                    Button("Painel da skill embaixo") { UserDefaults.standard.set(true, forKey: "detailAtBottom") }
                        .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    Button("Painel da skill à direita") { UserDefaults.standard.set(false, forKey: "detailAtBottom") }
                        .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    Divider()
                    Button("Reescanear") { Task { await model.rescan() } }.keyboardShortcut("r", modifiers: .command)
                }
            }
    }
}
