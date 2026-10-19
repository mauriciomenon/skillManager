import SwiftUI
import SkillCore

struct ContentView: View {
    @Bindable var model: Model
    @State private var columns = NavigationSplitViewVisibility.all
    @AppStorage("ui.newAtLaunch") private var newAtLaunch = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(model: model)
        } content: {
            SkillList(model: model)
        } detail: {
            DetailView(model: model)
        }
        .toolbar {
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
        .modifier(ModelSheets(model: model, ui: .classic))   // folhas compartilhadas: so abrem aqui quando esta e a interface ativa
        .onChange(of: model.gridItems?.id) { _, id in if id != nil { openWindow(id: "grid") } }   // grade = janela propria
        .onChange(of: model.centralRequest) { _, r in if r != nil { openWindow(id: "central") } }  // interface nova = janela propria
        .modifier(Themed(skin: model.skin))
        .frame(minWidth: 1120, minHeight: 640)
        .task {
            await model.start()
            if newAtLaunch { model.centralRequest = UUID() }   // preferencia: abrir tambem a interface nova
        }
    }
}

/// Grade aberta sem lista (o macOS restaurou so ela ao reabrir o app, ou o catalogo ainda nao carregou): volta para a janela
/// principal, que carrega o catalogo, e fecha a grade vazia.
struct GridPlaceholder: View {
    @Environment(\.dismissWindow) private var dismissWindow
    var body: some View {
        // grade restaurada pelo macOS sem dados: so fecha (abrir a classica por cima confundia quem usa a interface nova)
        Text("Abra pelo botão “Grade skills × ferramentas” (⇧⌘T).").padding(40)
            .onAppear { dismissWindow(id: "grid") }
    }
}

@main struct SkillManagerApp: App {
    @State private var model = Model()
    @AppStorage("ui.newAtLaunch") private var newAtLaunch = false   // duas interfaces do mesmo app: a classica sempre; a nova se marcado
    @AppStorage("cli.forwardGitHubToken") private var forwardGitHubToken = false
    // os comandos abrem a janela DIRETO: antes dependiam da classica aberta para observar o pedido (fechada, ⇧⌘C nao fazia nada)
    @Environment(\.openWindow) private var openWindow
    var body: some Scene {
        // instancia unica (Window, nao WindowGroup): openWindow(id: "main") traz a existente; antes a grade restaurada abria outra
        Window("Skill Manager", id: "main") { ContentView(model: model) }.defaultSize(width: 1480, height: 860)
            .commands {
                CommandMenu("Skills") {
                    Button("Ver log") { model.showLog(); openWindow(id: "main") }.keyboardShortcut("l", modifiers: [.command, .shift])
                    Button("Gráficos de evolução") { model.sidebar = .history; model.historyTab = 3; openWindow(id: "main") }.keyboardShortcut("g", modifiers: [.command, .shift])
                    Button("Backups") { model.sidebar = .history; model.historyTab = 2; openWindow(id: "main") }
                    Divider()
                    Toggle("Abrir a interface nova ao iniciar", isOn: $newAtLaunch)
                    // padrao DESLIGADO: o app nao precisa de token; ligar so serve para repositorio privado. O app nao guarda token:
                    // repassa o GITHUB_TOKEN/GH_TOKEN que ja estiver no ambiente, e so para o `skills` instalado e confiavel.
                    Toggle("Repassar GITHUB_TOKEN do ambiente ao CLI skills", isOn: $forwardGitHubToken)
                    Button("Abrir a interface nova…") { openWindow(id: "central") }
                        .keyboardShortcut("c", modifiers: [.command, .shift])   // com 0 skills tambem: dali se instala a primeira
                    // na interface nova: todas (o filtro/selecao da classica nao vale la -- caca de 15/10)
                    Button("Grade skills × ferramentas…") { model.gridItems = Model.ItemGroup(items: model.activeUI == .new ? model.items : model.selection.isEmpty ? model.visible : model.selectedItems) }
                        .disabled(model.items.isEmpty)   // catalogo ainda nao carregou: grade vazia nao ajuda
                        .keyboardShortcut("t", modifiers: [.command, .shift])
                    Button("Plugins do Claude…") { model.editingPlugins = true }
                    Divider()
                    Menu("Exportar a lista inteira") {
                        ForEach(GridExport.Format.allCases, id: \.self) { f in Button(f.rawValue.uppercased() + "…") { model.exportFullList(f) } }
                    }.disabled(model.items.isEmpty)
                    Button("Exportar decisões (outra máquina)…") { model.exportDecisions() }
                    Button("Importar decisões…") { model.importDecisions() }
                    Divider()
                    // como o botao da barra: Cmd-R repetido durante um scan nao abre outra varredura do disco (revisao 11, P-17)
                    Button("Reescanear") { Task { await model.rescan() } }.keyboardShortcut("r", modifiers: .command).disabled(model.scanning)
                }
            }
        // Depois da principal: a primeira cena e a que abre ao iniciar.
        Window("Skill Manager (nova interface)", id: "central") {
            // sempre a janela de verdade: com 0 skills (maquina nova) e dali que se instala a primeira
            CentralWindow(model: model).modifier(Themed(skin: model.skin))
        }
        .defaultSize(width: 1200, height: 800)
        Window("Grade skills × ferramentas", id: "grid") {
            Group {
                if let g = model.gridItems, !g.items.isEmpty { GridWindow(model: model, opened: g.items).id(g.id) }
                else { GridPlaceholder() }
            }.modifier(Themed(skin: model.skin))
        }
        .defaultSize(width: 1500, height: 950)
    }
}
