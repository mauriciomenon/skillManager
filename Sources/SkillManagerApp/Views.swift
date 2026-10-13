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
                row(Entry(id: .filter(.broken), title: "Links quebrados", icon: "link.badge.plus", tint: skin.bad))
                row(Entry(id: .filter(.verified), title: "Verificadas", icon: "checkmark.seal", tint: skin.ok))
                row(Entry(id: .filter(.misplaced), title: "Fora da regra", icon: "exclamationmark.lock", tint: skin.warn))
                row(Entry(id: .filter(.restricted), title: "Restritas", icon: "lock"))
                row(Entry(id: .filter(.plugins), title: "De plugins", icon: "puzzlepiece.extension"))
                row(Entry(id: .filter(.noOrigin), title: "Locais, sem origem", icon: "questionmark.folder"))
            }
            Section("Recuperação") {
                row(Entry(id: .recovery, title: "Perdidas do depósito", icon: "arrow.uturn.backward.circle", tint: skin.bad))
            }
            Section("Pastas") {
                row(Entry(id: .folders, title: "Candidatas e projetos", icon: "folder.badge.plus", tint: skin.accent))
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
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
    }

    private func row(_ e: Entry) -> some View {
        let n: Int
        switch e.id { case .filter(let f): n = model.count(f); case .recovery: n = model.lostNames.count; case .folders: n = model.proposedFolders.count; case .history: n = model.recoveries.count }
        return HStack {
            Label { Text(e.title).lineLimit(1) } icon: { Image(systemName: e.icon).foregroundStyle(e.tint ?? skin.muted) }
            Spacer(minLength: 4)
            Text("\(n)").font(.callout.monospacedDigit()).foregroundStyle(skin.muted)
        }
        .tag(e.id)
        .opacity(n == 0 && e.id != .filter(.all) ? 0.55 : 1)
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
            SuggestionsBanner(model: model)
            FilterBar(model: model)
            rows
        }
        .navigationSplitViewColumnWidth(min: 460, ideal: 560)
    }

    private var rows: some View {
        List(model.visible, selection: $model.selection) { item in
            SkillRow(item: item).tag(item.id)
        }
        .listStyle(.inset)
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

struct SkillRow: View {
    let item: CatalogItem
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(skin.color(item.health)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(skin.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if item.restrictedTo != nil { Image(systemName: "lock.fill").font(.caption).foregroundStyle(skin.muted) }
            if item.verified { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(skin.ok).help("Conteúdo confere com o lock") }
            ToolChips(tools: item.harnesses)
        }
        .padding(.vertical, 3)
    }

    private var icon: String { item.broken ? "link.badge.plus" : item.health == .ok ? "circle.fill" : "exclamationmark.triangle.fill" }
    private var subtitle: String {
        if item.broken { return "Link quebrado — o destino não existe" }
        if let o = item.origin { return item.originInherited ? "\(o) · origem herdada" : o }
        return item.kind == .plugin ? "Plugin · \(item.container ?? "desconhecido")" : "Local, sem origem"
    }
}

/// Ate 3 ferramentas; o resto vira "+N". Largura estavel: a coluna nao "pula" de linha para linha.
struct ToolChips: View {
    let tools: [String]
    @Environment(\.skin) private var skin
    var body: some View {
        HStack(spacing: 4) {
            ForEach(tools.prefix(3), id: \.self) { chip($0) }
            if tools.count > 3 { chip("+\(tools.count - 3)") }
        }
    }
    private func chip(_ s: String) -> some View {
        Text(s).font(.caption2).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
            .background(skin.panel, in: Capsule()).overlay(Capsule().strokeBorder(skin.muted.opacity(0.25)))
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
        .navigationSplitViewColumnWidth(min: 300, ideal: 380)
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

            group("Origem") {
                if let o = item.origin { fact("Repositório", o); if item.originInherited { note("Herdada pelo nome da pasta: não é fato do lock.") } }
                else { note(item.kind == .plugin ? "Skill do plugin \(item.container ?? "?"): o lock do npx skills não a controla." : "Sem origem conhecida (local).") }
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
                            Button("Remover do depósito…", role: .destructive) { model.removeSkills([item]) }
                        }
                    } else {
                        note("Sem entrada no lock: o CLI não a atualiza. Remover apaga a pasta do depósito.")
                        Button("Remover do depósito…", role: .destructive) { model.removeSkills([item]) }
                    }
                }
            }

            if item.broken {
                group("Link quebrado") {
                    note("O destino não existe mais. Restaure uma cópia verificada, reaponte ao depósito ou remova o link.")
                    if let cands = model.lost[item.dir], !cands.isEmpty {
                        ForEach(cands, id: \.source) { c in CandidateRow(model: model, c: c) }
                    }
                    if let o = item.origin, model.lost[item.dir] == nil {
                        note("Sem cópia local para restaurar. O lock conhece a origem; reinstale com:")
                        Text("npx skills add \(o) -g").font(.callout.monospaced()).textSelection(.enabled)
                    }
                    HStack {
                        Button("Reapontar…") { model.propose(.repairLinks, items: [item]) }.help("Aponta os links de volta para a pasta de mesmo nome no depósito")
                        Button("Remover links…", role: .destructive) { model.propose(.removeDeadLinks, items: [item]) }
                    }
                }
            }

            if let d = model.detail, !d.issues.isEmpty {
                group("Problemas (\(d.issues.count))") {
                    ForEach(Array(d.issues.enumerated()), id: \.offset) { _, i in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: i.severity == "bad" ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(i.severity == "bad" ? skin.bad : skin.warn).font(.caption)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(i.code).font(.callout.weight(.medium))
                                if !i.detail.isEmpty { Text(i.detail).font(.caption).foregroundStyle(skin.muted).textSelection(.enabled) }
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
