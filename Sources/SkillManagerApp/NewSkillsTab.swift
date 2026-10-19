import SwiftUI
import AppKit
import SkillCore

/// Interface NOVA, aba Skills: lista com busca e filtro proprios (independente da selecao/filtros da interface classica) e o detalhe
/// da skill escolhida com tudo que da para fazer com ela. Cada botao diz o que acontece; o que abre outra tela termina em "…".
struct NewSkillsTab: View {
    @Bindable var model: Model
    @Binding var picked: CatalogItem.ID?
    let openEditor: () -> Void
    @Environment(\.skin) private var skin
    @State private var search = ""
    @State private var show: Show = .all
    @State private var detail: CatalogDetail?
    @State private var detailError: String?
    @State private var archive: [(url: URL, record: SkillArchive.Record)] = []
    @State private var archiveError: String?

    enum Show: String, CaseIterable, Identifiable {
        case all = "Todas", problems = "Com problema", favorites = "Favoritas", protected = "Protegidas", configOff = "Desligadas na config"
        var id: String { rawValue }
        func matches(_ i: CatalogItem) -> Bool {
            switch self {
            case .all: true
            case .problems: i.health != .ok
            case .favorites: i.favorite
            case .protected: i.isProtected
            case .configOff: !i.configOff.isEmpty
            }
        }
    }

    /// Cache por (versao dos itens, busca, filtro): sem ele cada clique na lista refiltrava e reordenava as ~670 skills duas vezes.
    /// Classe guardada em @State: atualizar o cache nao provoca outro redesenho.
    private final class RowsCache { var key: String?; var rows: [CatalogItem] = [] }
    @State private var cache = RowsCache()
    private var rows: [CatalogItem] {
        let key = "\(model.itemsVersion)|\(model.items.count)|\(show.rawValue)|\(search)"   // ler `items` mantem o rastreio do SwiftUI
        if cache.key == key { return cache.rows }
        cache.rows = model.items.filter { show.matches($0) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.description.localizedCaseInsensitiveContains(search)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        cache.key = key
        return cache.rows
    }
    /// Tons pastel, amenos (nao cansam numa lista de 670 linhas): verde saudavel, amarelo aviso, laranja desligada na config ou fora
    /// da regra, vermelho problema ou atalho quebrado.
    static let pastelRed = Color(red: 0.90, green: 0.60, blue: 0.60), pastelOrange = Color(red: 0.95, green: 0.74, blue: 0.55)
    static let pastelYellow = Color(red: 0.93, green: 0.86, blue: 0.58), pastelGreen = Color(red: 0.64, green: 0.81, blue: 0.67)
    static func dot(_ i: CatalogItem) -> Color {
        if i.broken || i.health == .bad { return pastelRed }
        if !i.configOff.isEmpty || !i.misplacedTools.isEmpty { return pastelOrange }
        if i.health == .warn { return pastelYellow }
        return pastelGreen
    }
    /// Bolinha de gravidade de um aviso ("bad" vermelho pastel, resto amarelo pastel): texto do aviso fica neutro.
    static func severityDot(_ severity: String) -> some View {
        Circle().fill(severity == "bad" ? pastelRed : pastelYellow).frame(width: 8, height: 8)
    }
    private var item: CatalogItem? { picked.flatMap { id in model.items.first { $0.id == id } } }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Buscar por nome ou descrição", text: $search).textFieldStyle(.roundedBorder)
                    Picker("", selection: $show) { ForEach(Show.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 190)
                }
                Text("\(rows.count) de \(model.items.count) skills").font(.caption).foregroundStyle(skin.muted)
                Table(rows, selection: $picked) {
                    TableColumn("Nome") { i in
                        HStack(spacing: 6) {
                            // bolinha de estado em coluna fixa no comeco (alinhada na vertical); texto da linha sem cor (pedido do usuario)
                            Circle().fill(Self.dot(i)).frame(width: 8, height: 8).frame(width: 10).help(i.healthTitle)
                            if i.favorite { Image(systemName: "star.fill").foregroundStyle(skin.muted).font(.caption2) }
                            if i.isProtected { Image(systemName: "lock.shield").font(.caption2).foregroundStyle(skin.muted) }
                            Text(i.name)
                        }
                    }
                    TableColumn("Estado") { i in Text(i.healthTitle).foregroundStyle(skin.muted) }.width(170)
                    TableColumn("Ferramentas") { i in ToolChips(tools: i.harnesses, off: i.configOff) }
                }
                .contextMenu(forSelectionType: CatalogItem.ID.self) { ids in
                    if ids.count == 1, let i = model.items.first(where: { ids.contains($0.id) }) { AIPromptMenu(model: model, item: i) }
                }
            }.frame(minWidth: 480, maxHeight: .infinity, alignment: .top).padding(.trailing, 6)

            Group {
                if let i = item { ScrollView { detailView(i).padding(14).frame(maxWidth: .infinity, alignment: .leading) } }
                else { ContentUnavailableView("Escolha uma skill na lista", systemImage: "list.bullet.rectangle") }
            }.frame(minWidth: 380, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)   // HSplitView dentro de TabView nao ocupa a altura sozinho
        .task(id: "\(picked ?? "")|\(model.scansApplied)") { await loadDetail() }   // tambem apos rescan com a mesma selecao
    }

    private func loadDetail() async {
        detail = nil; detailError = nil; archive = []; archiveError = nil
        guard let i = item, let db = model.db else { return }
        if i.kind == .pure {
            let dir = i.dir
            do { let a = try await Task.detached { try SkillArchive.list(dir, root: StateBackup.skillArchive) }.value; if !Task.isCancelled { archive = a } }
            catch { if !Task.isCancelled { archiveError = "\(error)" } }
        }
        do { let d = try await db.detail(of: i); if !Task.isCancelled { detail = d } }   // trocou de skill no meio: resultado velho nao entra
        catch { if !Task.isCancelled { detailError = "\(error)" } }
    }

    @ViewBuilder private func detailView(_ i: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(i.name).font(.title2.weight(.semibold))
                Text(i.provenanceLabel).font(.callout).foregroundStyle(skin.muted)
                if !i.description.isEmpty { Text(i.description).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                Text(i.key).font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            }

            section("Ações") {
                HStack {
                    Button("Abrir no editor (aba Editor)") { openEditor() }.disabled(i.broken)
                    Button(i.favorite ? "Tirar das favoritas" : "Favoritar") { model.toggleFavorite([i]) }
                    Button(i.isProtected ? "Liberar proteção" : "Proteger") { model.setProtected([i], !i.isProtected) }
                }
                HStack {
                    Button("Ferramentas desta skill…") { model.editingTools = Model.ItemGroup(items: [i]) }.disabled(!i.inDepot)
                        .help(i.inDepot ? "Liga/desliga por atalho em cada ferramenta (plano para aprovar, com desfazer)" : "Só skills da pasta global (~/.agents/skills)")
                    Button("Tirar de ferramentas…") { model.multiRemoval = Model.ItemGroup(items: [i]) }
                    Button("Na grade…") { model.gridItems = Model.ItemGroup(items: [i]) }
                }
                HStack {
                    Button("Restringir a ferramentas…") { model.editingRestriction = Model.ItemGroup(items: [i]) }
                    Button("Tema…") { model.editingTheme = Model.ItemGroup(items: [i]) }
                    Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.key)]) }
                }
                // linha por projeto aprovado: atalhos (so skill da pasta global) e config DO PROJETO (onde a skill ja aparece nele)
                let links = i.inDepot && i.kind == .pure
                // so projeto com alguma acao: um nome solto acima de "Desligar so no Claude" parecia a config do projeto (e e a global)
                ForEach(model.approvedFolders.filter { $0.kind == .project && (links || !projectConfigFamilies(i, project: $0.path).isEmpty) }) { p in
                    HStack {
                        Text(URL(fileURLWithPath: p.path).lastPathComponent).font(.callout)
                        if links { Button("Ligar neste projeto…") { model.proposeProjectLinks(i, project: p.path, add: true) } }
                        if links && i.projects.contains(p.path) { Button("Tirar deste projeto…") { model.proposeProjectLinks(i, project: p.path, add: false) } }
                        ForEach(projectConfigFamilies(i, project: p.path), id: \.family) { f in
                            let off = model.isProjectConfigOff(i, f.family, project: p.path)
                            Button(off ? "Religar no \(f.name) neste projeto" : "Desligar no \(f.name) neste projeto") {
                                model.setConfigOff([i], family: f.family, off: !off, project: p.path)
                            }.disabled(!off && i.isProtected).help("grava em \(f.file) do projeto, com backup")
                        }
                    }.controlSize(.small)
                }
                if i.inDepot && i.realCopies > 1 && i.kind == .pure {
                    HStack {
                        Button("Trocar cópias por atalho…") { model.openCopyToLink([i]) }
                        Text("\(i.realCopies - 1) cópia(s) real(is) fora da pasta global").font(.caption).foregroundStyle(skin.muted)
                    }
                }
                ForEach(Model.configFamilies, id: \.self) { fam in
                    if !model.seenBy([i], fam).isEmpty {
                        let off = model.isConfigOff(i, fam), name = Model.configName(fam)
                        HStack {
                            Button(off ? "Religar no \(name)" : "Desligar só no \(name)") { model.setConfigOff([i], family: fam, off: !off) }
                                .disabled(!off && i.isProtected)
                            Text(off ? "desligada na config do \(name)" : "grava na config do \(name), com backup").font(.caption).foregroundStyle(skin.muted)
                        }
                    }
                }
            }

            section("Onde aparece (\(i.harnesses.count))") {
                ToolChips(tools: i.harnesses, off: i.configOff)
                OtherVersionsLine(model: model, item: i)
                if let r = i.restrictedTo { Text("Restrita a: \(r.joined(separator: ", "))").font(.caption).foregroundStyle(skin.warn) }
                if !i.misplacedTools.isEmpty { Text("Fora da regra em: \(i.misplacedTools.joined(separator: ", "))").font(.caption).foregroundStyle(skin.bad) }
            }

            section("Avisos") {
                if let e = detailError { Text("Detalhes ilegíveis: \(e)").font(.caption).foregroundStyle(skin.bad) }
                else if let d = detail {
                    if d.issues.isEmpty { Label("Nenhum aviso", systemImage: "checkmark.circle").font(.caption).foregroundStyle(skin.ok) }
                    ForEach(Array(d.issues.enumerated()), id: \.offset) { _, x in
                        let g = IssueGuide.guide(x.code)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) { Self.severityDot(x.severity); Text(g.title).font(.callout.weight(.semibold)) }
                            Text(g.impact).font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                            Text("O que o app faz: \(IssueGuide.appDoes(x.code))").font(.caption).fixedSize(horizontal: false, vertical: true)
                            if [.useFolderName, .editDescription].contains(IssueGuide.appFix(x.code)) || x.code == "YAML_INVALID" {
                                Button("Corrigir no editor (aba Editor)") { openEditor() }.controlSize(.small)
                            }
                        }
                    }
                } else { ProgressView().controlSize(.small) }
            }

            if i.kind == .pure {
                section("Arquivo da skill (\(archive.count))") {
                    Text("Antes de cada atualizar/desinstalar pelo CLI, o app guarda o SKILL.md e a entrada do lock. Só o texto do SKILL.md, não os outros arquivos.")
                        .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                    if let e = archiveError { Text("Arquivo ilegível: \(e)").font(.caption).foregroundStyle(skin.bad) }
                    else if archive.isEmpty { Text("Nenhuma versão guardada ainda.").font(.caption).foregroundStyle(skin.muted) }
                    ForEach(archive, id: \.url) { a in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(a.record.savedAt) · \(a.record.op)").font(.callout.monospacedDigit())
                                Text(a.record.note ?? a.record.source ?? "sem origem no lock").font(.caption).foregroundStyle(skin.muted).lineLimit(1)
                            }
                            Spacer()
                            Button("Copiar SKILL.md") {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a.record.skillMD ?? "", forType: .string)
                                model.status = "SKILL.md de \(a.record.savedAt) copiado"
                            }.disabled(a.record.skillMD == nil).help(a.record.skillMD == nil ? "Este registro só tem metadados" : "Copia o texto guardado")
                            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([a.url]) }
                        }.controlSize(.small)
                    }
                }
            }
        }
    }

    /// Familias JSON com config de projeto cuja ferramenta ve a skill NESTE projeto (exposicao com `project_root`, do detalhe).
    /// ponytail: pi fica de fora (`.pi/settings.json` usa caminhos relativos a `.pi`; o nucleo nao o le).
    /// Ferramentas com config DE PROJETO que o app edita e que veem a skill neste projeto: Claude (`.claude/settings.local.json`)
    /// e as familias JSON com `project`.
    private struct ProjectConfig: Hashable { let family, name, file: String }
    private func projectConfigFamilies(_ i: CatalogItem, project: String) -> [ProjectConfig] {
        guard i.projects.contains(project), let d = detail else { return [] }
        let tools = d.exposures.filter { $0["project_root"]?.string == project }.compactMap { $0["tool"]?.string }
        let claude = tools.contains { $0.hasPrefix("claude-code") } ? [ProjectConfig(family: "claude-code", name: "Claude", file: ".claude/settings.local.json")] : []
        return claude + ToolConfig.jsonFamilies.compactMap { f in
            f.project.flatMap { p in tools.contains { $0.hasPrefix(f.family) } ? ProjectConfig(family: f.family, name: f.name, file: p) : nil }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline); content() }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}
