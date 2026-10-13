import SwiftUI
import SkillCore

// MARK: Barra lateral — filtros com contagem (o que o usuario quer saber: "quantas tem problema?", "o que so o Claude ve?")
struct SidebarView: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin

    private struct Entry: Identifiable { let id: Model.SidebarItem; let title: String; let icon: String; var tint: Color? = nil }

    var body: some View {
        List(selection: Binding<Model.SidebarItem?>(get: { model.sidebar }, set: { if let s = $0 { model.sidebar = s } })) {
            Section("Biblioteca") {
                row(Entry(id: .filter(.all), title: "Todas", icon: "square.stack.3d.up"))
                row(Entry(id: .filter(.problems), title: "Com problema", icon: "exclamationmark.triangle", tint: skin.warn))
                row(Entry(id: .filter(.broken), title: "Atalhos quebrados", icon: "link.badge.plus", tint: skin.bad))
                row(Entry(id: .filter(.verified), title: "Verificadas", icon: "checkmark.seal", tint: skin.ok))
                row(Entry(id: .filter(.misplaced), title: "Fora da regra", icon: "exclamationmark.lock", tint: skin.warn))
                row(Entry(id: .filter(.restricted), title: "Restritas", icon: "lock"))
                row(Entry(id: .filter(.plugins), title: "De plugins", icon: "puzzlepiece.extension"))
                row(Entry(id: .filter(.noOrigin), title: "Origem desconhecida", icon: "questionmark.folder"))
            }
            Section("Recuperação") {
                row(Entry(id: .recovery, title: "Sumiram da pasta global", icon: "arrow.uturn.backward.circle", tint: skin.bad))
            }
            Section("Outras pastas") {
                row(Entry(id: .folders, title: "Pastas e projetos", icon: "folder.badge.plus", tint: skin.accent))
            }
            Section("Projetos") {
                // Visao por projeto: so projetos aprovados (o app nunca varre o HOME). Nome = ultima pasta; caminho no tooltip.
                ForEach(model.projects, id: \.self) { p in
                    row(Entry(id: .filter(.project(p)), title: URL(fileURLWithPath: p).lastPathComponent, icon: "folder")).help(p)
                }
                if model.projects.isEmpty {
                    Text("Nenhum ainda: adicione em “Pastas e projetos”.").font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Registro") {
                row(Entry(id: .history, title: "Histórico e log", icon: "clock.arrow.circlepath"))
            }
            if !model.tools.isEmpty {
                Section("Ferramentas") { ForEach(model.tools, id: \.self) { row(Entry(id: .filter(.tool($0)), title: $0, icon: "terminal")) } }
            }
            if !model.themes.isEmpty {
                Section("Temas") { ForEach(model.themes, id: \.self) { row(Entry(id: .filter(.theme($0)), title: $0, icon: "tag")) } }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(skin.panel)
        .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
    }

    private func row(_ e: Entry) -> some View {
        let n: Int
        switch e.id { case .filter(let f): n = model.count(f); case .recovery: n = model.lostNames.count; case .folders: n = model.proposedFolders.count; case .history: n = model.recoveries.count }
        return SidebarRowView(title: e.title, icon: e.icon, tint: e.tint, count: n)
        .tag(e.id)
        .opacity(n == 0 && e.id != .filter(.all) ? 0.55 : 1)
    }
}

/// Linha da barra lateral: o icone colorido e a contagem cinza viram BRANCOS quando a linha esta selecionada (senao somem no azul).
struct SidebarRowView: View {
    let title: String, icon: String, tint: Color?, count: Int
    @Environment(\.skin) private var skin
    @Environment(\.backgroundProminence) private var prominence
    var body: some View {
        let sel = prominence == .increased
        HStack {
            Label { Text(title).lineLimit(1).truncationMode(.tail) } icon: { Image(systemName: icon).foregroundStyle(sel ? Color.white : (tint ?? skin.muted)) }
            Spacer(minLength: 4)
            Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(sel ? Color.white.opacity(0.85) : skin.muted)
        }
    }
}

// MARK: Lista
struct SkillList: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin

    var body: some View {
        switch model.sidebar {
        case .recovery: RecoveryView(model: model)
        case .folders: FoldersView(model: model)
        case .history: HistoryView(model: model)
        case .filter: list
        }
    }

    /// Filtros e sugestoes ficam FORA da lista (VStack): `safeAreaInset` no topo de uma List do macOS rola junto com o conteudo e some.
    private var list: some View {
        VStack(spacing: 0) {
            if case .filter(.tool(let t)) = model.sidebar { ToolHeader(model: model, tool: t) }
            SuggestionsBanner(model: model)
            FilterBar(model: model)
            rows
        }
        .navigationSplitViewColumnWidth(min: 560, ideal: 820)
    }

    /// Tabela com colunas (clique no cabecalho para ordenar; arraste a divisoria para alargar). A descricao tem coluna propria.
    private var rows: some View {
        Table(model.visible, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Nome", value: \.name) { item in
                HStack(spacing: 6) {
                    Image(systemName: item.broken ? "link.badge.plus" : item.health == .ok ? "circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption).tinted(health: item.health == .ok ? .ok : item.health).frame(width: 14)
                    Text(item.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle).tinted(.fg)
                    if item.realCopies > 1 { Text("×\(item.realCopies)").font(.caption.monospacedDigit()).tinted(.muted).help("\(item.realCopies) cópias idênticas desta skill") }
                    if item.restrictedTo != nil { Image(systemName: "lock.fill").font(.caption2).tinted(.muted) }
                    if item.verified { Image(systemName: "checkmark.seal.fill").font(.caption2).tinted(.ok).help("Conteúdo confere com o registro do npx skills") }
                }
            }.width(min: 170, ideal: 240)
            TableColumn("Estado", value: \.health) { item in
                Text(item.healthTitle).font(.callout).tinted(health: item.health).lineLimit(1)
                    .help(item.topIssue.map { IssueGuide.guide($0).impact } ?? "Sem avisos")
            }.width(min: 130, ideal: 170)
            TableColumn("Origem", value: \.provenanceLabel) { item in
                Text(item.broken ? "—" : item.provenanceLabel).font(.callout).lineLimit(1).truncationMode(.tail).tinted(.fg).help(item.broken ? "" : item.provenanceLabel)
            }.width(min: 200, ideal: 270)
            TableColumn("Ferramentas", value: \.harnessCount) { item in
                HStack(spacing: 6) { Text("\(item.harnessCount)").font(.callout.monospacedDigit()).tinted(.fg).frame(minWidth: 24, alignment: .trailing); ToolChips(tools: item.harnesses, max: 1) }
            }.width(min: 130, ideal: 180)
            // Descricao por ULTIMO e flexivel: ocupa o que sobra, sem empurrar as colunas importantes para fora da tela.
            TableColumn("Descrição", value: \.description) { item in
                Text(item.description.isEmpty ? "—" : item.description).font(.callout).tinted(.muted).lineLimit(2).help(item.description)
            }.width(min: 160, ideal: 360)
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if model.visible.isEmpty {
                ContentUnavailableView(model.items.isEmpty ? "Nenhuma skill ainda" : "Nada encontrado",
                                       systemImage: model.items.isEmpty ? "tray" : "magnifyingglass",
                                       description: Text(model.items.isEmpty ? model.status : "Ajuste a busca ou escolha outro filtro."))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { StatusBar(model: model) }
    }
}

/// Ate `max` ferramentas; o resto vira "+N". Na linha selecionada (fundo azul) o texto vira branco: o fundo da capsula
/// tem de ficar translucido, senao era capsula branca com texto branco (visto com a janela ativa).
struct ToolChips: View {
    let tools: [String]
    var max = 3
    @Environment(\.skin) private var skin
    @Environment(\.backgroundProminence) private var prominence
    var body: some View {
        HStack(spacing: 4) {
            ForEach(tools.prefix(max), id: \.self) { chip($0) }
            if tools.count > max { chip("+\(tools.count - max)") }
        }
    }
    private func chip(_ s: String) -> some View {
        let sel = prominence == .increased
        return Text(s).font(.caption2).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(sel ? Color.white : skin.fg)
            .background(sel ? Color.white.opacity(0.2) : skin.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(sel ? Color.white.opacity(0.5) : skin.muted.opacity(0.25)))
    }
}

struct StatusBar: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 8) {
            if model.scanning { ProgressView().controlSize(.small) }
            Text(model.visible.count == model.items.count ? "\(model.items.count) skills" : "\(model.visible.count) de \(model.items.count)")
                .font(.caption.weight(.medium))
            Text(model.status).font(.caption).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.tail)
            Spacer()
            if model.canUndo { Button("Desfazer último") { model.undoLast() }.controlSize(.small) }
            if let p = model.pending {
                Button("Revisar…") { confirming = true }.controlSize(.small).buttonStyle(.borderedProminent)
                    .confirmationDialog(p.message, isPresented: $confirming, titleVisibility: .visible) {
                        Button("Aceitar", role: .destructive) { Task { await model.accept(p) } }
                        Button("Cancelar", role: .cancel) {}
                    }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(skin.panel).overlay(alignment: .top) { Divider() }
    }
}

// MARK: Detalhe
struct DetailView: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin

    var body: some View {
        Group {
            if let item = model.selected {
                ScrollView { content(item).padding(20).frame(maxWidth: .infinity, alignment: .leading) }
            } else if model.selection.count > 1 {
                BulkDetail(model: model)
            } else {
                ContentUnavailableView("Selecione uma skill", systemImage: "sidebar.right", description: Text("Origem, onde aparece e problemas ficam aqui."))
            }
        }
        .navigationSplitViewColumnWidth(min: 300, ideal: 360)
    }

    @ViewBuilder private func content(_ item: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.name).font(.title2.weight(.semibold)).textSelection(.enabled)
                HStack(spacing: 6) {
                    badge(item.health.label, color: skin.color(item.health))
                    if item.verified { badge("Verificada", color: skin.ok, icon: "checkmark.seal.fill") }
                    if item.kind == .plugin { badge("Plugin", color: skin.muted) }
                    if let t = item.theme { badge(t, color: skin.accent, icon: "tag") }
                }
            }
            if !item.description.isEmpty { Text(item.description).font(.callout).foregroundStyle(skin.muted).textSelection(.enabled) }
            if !item.broken {
                HStack {
                    Button { model.openDoc = Model.ItemGroup(items: [item]) } label: { Label("Ler e corrigir o SKILL.md…", systemImage: "doc.text") }
                    if item.inDepot { Button { model.editingTools = Model.ItemGroup(items: [item]) } label: { Label("Ferramentas…", systemImage: "link") } }
                }
                if !item.inDepot { Text("Ligar a outras ferramentas só vale para skills da pasta global (~/.agents/skills).").font(.caption).foregroundStyle(skin.muted) }
            }

            group("De onde vem") {
                fact("Origem", item.broken ? "—" : item.provenanceLabel)
                switch item.provenance {
                case .npx(let o):
                    fact("Repositório", o)
                    if item.originInherited { note("Herdada pelo nome da pasta: não é registro do npx skills.") }
                case .plugin(let p): note("Skill do plugin “\(p)”: quem a instala e atualiza é o plugin da ferramenta, não o npx skills.")
                case .copyOfPlugin(let p): note("Pasta solta, mas com o MESMO conteúdo de uma skill do plugin “\(p)”: provavelmente foi copiada ou sincronizada dele.")
                case .bundled(let t): note("Vem embutida na própria ferramenta (\(t)); ela a recria sozinha.")
                case .unknown: note(item.broken ? "O atalho está quebrado: não há pasta para identificar a origem." : "Nenhuma evidência: não está no registro do npx skills, nem em plugin, nem embutida. Foi instalada à mão ou por outro meio.")
                }
                if item.broken { fact("Links quebrados", "\(item.copies) em \(item.harnesses.count) ferramenta(s)") }
                else { fact("Caminho", item.key, mono: true) }
            }

            group("Restrição") {
                if let only = item.restrictedTo {
                    fact("Só deve aparecer em", only.joined(separator: ", "))
                    if !item.misplacedTools.isEmpty {
                        note("Vista fora da lista por: \(item.misplacedTools.joined(separator: ", ")).", color: skin.warn)
                        Button("Remover links indevidos…") { model.propose(.removeMisplaced, items: [item]) }
                    }
                } else {
                    note("Sem restrição: pode aparecer em qualquer ferramenta.")
                }
                Button(item.restrictedTo == nil ? "Restringir a ferramentas…" : "Editar restrição…") { model.editingRestriction = Model.ItemGroup(items: [item]) }
            }

            if !Model.cliTargets([item]).isEmpty {
                group("Gerenciar (CLI skills)") {
                    if item.origin != nil && !item.originInherited {
                        note("Instalada pelo npx skills: o CLI atualiza e remove.")
                        HStack {
                            Button("Atualizar…") { model.updateSkills([item]) }
                            Button("Desinstalar de todas as ferramentas…", role: .destructive) { model.removeSkills([item]) }
                        }
                    } else {
                        note("Sem registro do npx skills: ele não a atualiza. Desinstalar apaga a pasta de ~/.agents/skills e a skill some de todas as ferramentas.")
                        Button("Desinstalar de todas as ferramentas…", role: .destructive) { model.removeSkills([item]) }
                    }
                }
            }

            if item.broken {
                group("Link quebrado") {
                    note("O destino não existe mais. Restaure uma cópia verificada, reaponte à pasta global ou remova o link.")
                    if let cands = model.lost[item.dir], !cands.isEmpty {
                        ForEach(cands, id: \.source) { c in CandidateRow(model: model, c: c) }
                    }
                    if let o = item.origin, model.lost[item.dir] == nil {
                        note("Sem cópia local para restaurar. O lock conhece a origem; reinstale com:")
                        Text("npx skills add \(o) -g").font(.callout.monospaced()).textSelection(.enabled)
                    }
                    HStack {
                        Button("Reapontar…") { model.propose(.repairLinks, items: [item]) }.help("Aponta os links de volta para a pasta de mesmo nome na pasta global")
                        Button("Remover links…", role: .destructive) { model.propose(.removeDeadLinks, items: [item]) }
                    }
                }
            }

            if let d = model.detail, !d.issues.isEmpty {
                group("Avisos (\(d.issues.count))") {
                    ForEach(Array(d.issues.enumerated()), id: \.offset) { _, i in
                        let g = IssueGuide.guide(i.code)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: i.severity == "bad" ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(i.severity == "bad" ? skin.bad : skin.warn).font(.caption)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(g.title).font(.callout.weight(.semibold))
                                Text(IssueGuide.severityText(i.severity)).font(.caption2).foregroundStyle(i.severity == "bad" ? skin.bad : skin.warn)
                                Text(g.impact).font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                                Text("O que fazer: \(g.fix)").font(.caption).fixedSize(horizontal: false, vertical: true)
                                if !i.detail.isEmpty { Text("Detalhe: \(i.detail)").font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled) }
                                if ["HEAVY_DESC", "LONG_DESC", "NO_DESCRIPTION", "NAME_MISMATCH"].contains(i.code) {
                                    Button("Corrigir aqui…") { model.openDoc = Model.ItemGroup(items: [item]) }.controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }

            if let d = model.detail, !d.exposures.isEmpty {
                group("Onde aparece (\(d.exposures.count))") {
                    ForEach(Array(d.exposures.enumerated()), id: \.offset) { _, e in
                        let link = e["mode"]?.string == "symlink"
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: e["real_path"]?.string == nil ? "link.badge.plus" : link ? "link" : "doc.on.doc")
                                .foregroundStyle(e["real_path"]?.string == nil ? skin.bad : skin.muted).font(.caption)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(e["tool"]?.string ?? "?").font(.callout.weight(.medium))
                                Text(e["path"]?.string ?? "").font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
    }

    // Blocos reutilizados: mesma tipografia e espacamento em toda secao (a inconsistencia vinha de cada tela inventar o seu).
    private func group<C: View>(_ title: String, @ViewBuilder _ body: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(skin.muted).tracking(0.6)
            VStack(alignment: .leading, spacing: 8, content: body)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(skin.panel, in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private func fact(_ k: String, _ v: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.caption).foregroundStyle(skin.muted)
            Text(v).font(mono ? .callout.monospaced() : .callout).textSelection(.enabled)
        }
    }
    private func note(_ s: String, color: Color? = nil) -> some View { Text(s).font(.caption).foregroundStyle(color ?? skin.muted) }
    private func badge(_ s: String, color: Color, icon: String? = nil) -> some View {
        HStack(spacing: 3) { if let icon { Image(systemName: icon) }; Text(s) }
            .font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2).background(color.opacity(0.14), in: Capsule())
    }
}
