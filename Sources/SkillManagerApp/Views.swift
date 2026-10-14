import SwiftUI
import SkillCore

// MARK: Barra lateral — filtros com contagem (o que o usuario quer saber: "quantas tem problema?", "o que so o Claude ve?")
struct SidebarView: View {
    @Bindable var model: Model
    var embedded = false   // embaixo da lista: sem a largura de coluna de barra lateral (senao aperta a lista)
    @Environment(\.skin) private var skin

    private struct Entry: Identifiable { let id: Model.SidebarItem; let title: String; let icon: String; var tint: Color? = nil }

    var body: some View {
        List(selection: Binding<Model.SidebarItem?>(get: { model.sidebar }, set: { s in
            guard let s else { return }
            if case .view(let n) = s { model.applyView(n) } else { model.sidebar = s }   // visao salva = aplica e volta ao filtro dela
        })) {
            Section("Biblioteca") {
                row(Entry(id: .filter(.all), title: "Todas", icon: "square.stack.3d.up"))
                row(Entry(id: .filter(.favorites), title: "Favoritas", icon: "star.fill", tint: .yellow))
                row(Entry(id: .filter(.problems), title: "Com problema", icon: "exclamationmark.triangle", tint: skin.warn))
                row(Entry(id: .filter(.broken), title: "Atalhos quebrados", icon: "link.badge.plus", tint: skin.bad))
                row(Entry(id: .filter(.verified), title: "Verificadas", icon: "checkmark.seal", tint: skin.ok))
                row(Entry(id: .filter(.misplaced), title: "Fora da regra", icon: "exclamationmark.lock", tint: skin.warn))
                row(Entry(id: .filter(.reappeared), title: "Voltaram depois de tiradas", icon: "arrow.uturn.left.circle", tint: skin.warn))
                row(Entry(id: .filter(.restricted), title: "Restritas", icon: "lock"))
                row(Entry(id: .filter(.plugins), title: "De plugins", icon: "puzzlepiece.extension"))
                row(Entry(id: .filter(.noOrigin), title: "Origem desconhecida", icon: "questionmark.folder"))
            }
            if !model.savedViews.isEmpty {
                Section("Visões salvas") {
                    ForEach(model.savedViews) { v in
                        Label(v.name, systemImage: "line.3.horizontal.decrease.circle").lineLimit(1)
                            .tag(Model.SidebarItem.view(v.name))
                            .contextMenu { Button("Apagar visão “\(v.name)”", role: .destructive) { model.deleteView(v.name) } }
                    }
                }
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
                Section("Ferramentas") {
                    ForEach(model.tools, id: \.self) { t in
                        row(Entry(id: .filter(.tool(t)), title: t, icon: "terminal")).contextMenu { toolMenu(t) }
                    }
                }
            }
            if !model.themes.isEmpty {
                Section("Temas") { ForEach(model.themes, id: \.self) { row(Entry(id: .filter(.theme($0)), title: $0, icon: "tag")) } }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(skin.panel)
        .navigationSplitViewColumnWidth(min: embedded ? 200 : 210, ideal: embedded ? 1060 : 240, max: embedded ? 4000 : 320)
    }

    /// Clique direito numa ferramenta da barra lateral: as acoes da pagina dela, sem precisar abrir a pagina.
    @ViewBuilder private func toolMenu(_ t: String) -> some View {
        Button("Tirar todas as skills de \(t)… (\(model.count(.tool(t))))") { model.openToolRemoval(tool: t, onlySelected: false) }
        if !model.selection.isEmpty {
            Button("Tirar as \(model.selection.count) selecionadas de \(t)…") { model.openToolRemoval(tool: t, onlySelected: true) }
        }
        if let fam = Model.configFamily(t) {
            // SEM contagens aqui: este menu e montado para cada ferramenta da barra a cada mudanca de selecao, e contar
            // `selectedItems` refiltrava a lista inteira ~70 vezes (selecao ficou lenta). A conta acontece so no clique.
            let name = Model.configName(fam)
            Divider()
            if !model.selection.isEmpty {
                Button("Desligar as selecionadas só no \(name)") { model.setConfigOff(model.selectedItems, family: fam, off: true) }
                Button("Religar as selecionadas no \(name)") { model.setConfigOff(model.selectedItems, family: fam, off: false) }
            }
            Button("Revisar entradas do \(fam == "codex" ? "config.toml" : "settings.json")…") { model.reviewingConfig = fam }
            if fam == "claude-code" { Button("Plugins do Claude (ligar/desligar)…") { model.editingPlugins = true } }
        }
        Divider()
        Button("Abrir a página de \(t)") { model.sidebar = .filter(.tool(t)) }
        Button("Na lista: só as vistas por \(t)") { model.addColumnFilter(.init(column: .tool, value: t, exclude: false)) }
        Button("Na lista: sem as vistas por \(t)") { model.addColumnFilter(.init(column: .tool, value: t, exclude: true)) }
    }

    private func row(_ e: Entry) -> some View {
        let n: Int
        switch e.id { case .filter(let f): n = model.count(f); case .recovery: n = model.lostNames.count; case .folders: n = model.proposedFolders.count; case .history: n = model.recoveries.count; case .view: n = 0 }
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
        case .view: list
        case .filter: list
        }
    }

    /// Filtros e sugestoes ficam FORA da lista (VStack): `safeAreaInset` no topo de uma List do macOS rola junto com o conteudo e some.
    private var list: some View {
        VStack(spacing: 0) {
            if case .filter(.tool(let t)) = model.sidebar { ToolHeader(model: model, tool: t) }
            else if !model.criteria.tools.isEmpty {
                // Varias ferramentas marcadas no filtro: as acoes da pagina da ferramenta valem para todas elas.
                HStack(spacing: 10) {
                    Image(systemName: "terminal").foregroundStyle(skin.muted)
                    Text("Ferramentas: \(model.criteria.tools.sorted().joined(separator: ", "))").font(.callout).lineLimit(1).truncationMode(.tail)
                    Spacer()
                    let target = model.selection.isEmpty ? model.visible : model.selectedItems
                    Button("Tirar \(target.count) skill(s) destas ferramentas…") { model.multiRemoval = Model.ItemGroup(items: target) }
                        .disabled(target.isEmpty)
                }.padding(.horizontal, 14).padding(.vertical, 8).background(skin.panel).overlay(alignment: .bottom) { Divider() }
            }
            SuggestionsBanner(model: model)
            FilterBar(model: model)
            ViewBar(model: model)
            rows
        }
        .navigationSplitViewColumnWidth(min: 560, ideal: 820)
    }

    /// Tabela (SkillTable.swift): ordenar pelo cabecalho, colunas escolhidas pelo usuario, secoes quando agrupada.
    private var rows: some View {
        SkillTable(model: model)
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

/// Quantas ferramentas couberem; o resto vira "+N". Na linha selecionada (fundo azul) o texto vira branco: o fundo da capsula
/// tem de ficar translucido, senao era capsula branca com texto branco (visto com a janela ativa).
struct ToolChips: View {
    let tools: [String]
    /// Ferramentas que enxergam mas DESLIGAM na config: selo riscado e apagado.
    var off: Set<String> = []
    @Environment(\.skin) private var skin
    @Environment(\.backgroundProminence) private var prominence
    var body: some View {
        // Mostra quantas couberem (antes so 1: "claude-code +14" parecia que a skill era so do Claude). Lista inteira no tooltip.
        ViewThatFits(in: .horizontal) {
            ForEach([8, 5, 3, 2, 1], id: \.self) { n in row(n) }
        }
        .help(tools.map { off.contains($0) ? "\($0) (desligada na config)" : $0 }.joined(separator: ", "))
    }
    private func row(_ n: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(tools.prefix(n), id: \.self) { chip($0) }
            if tools.count > n { chip("+\(tools.count - n)") }
        }.fixedSize()
    }
    private func chip(_ s: String) -> some View {
        let sel = prominence == .increased
        return Text(s).font(.caption2).lineLimit(1).strikethrough(off.contains(s)).padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(sel ? Color.white : skin.fg).opacity(off.contains(s) ? 0.5 : 1)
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
            if model.canUndoAny { Button("Desfazer último") { model.undoLast() }.controlSize(.small) }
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
/// Secoes do painel: lado a lado quando ele esta embaixo (largo e baixo), uma embaixo da outra quando esta a direita (estreito e alto).
struct SectionsLayout<Content: View>: View {
    let wide: Bool
    @ViewBuilder let content: () -> Content
    var body: some View {
        if wide {
            // Uma linha, caixas de MESMA largura (maxWidth infinito divide igual) e MESMA altura (a da mais alta: fixedSize vertical).
            HStack(alignment: .top, spacing: 16) { content() }
        } else {
            VStack(alignment: .leading, spacing: 18) { content() }
        }
    }
}

struct DetailView: View {
    @Bindable var model: Model
    /// Painel EMBAIXO da lista: as secoes ficam lado a lado (usa a largura). A direita: uma embaixo da outra, como antes.
    var wide = false
    @Environment(\.skin) private var skin

    var body: some View {
        Group {
            if let item = model.selected {
                ScrollView { content(item).padding(20).frame(maxWidth: .infinity, alignment: .leading) }
            } else if model.selection.count > 1 {
                BulkDetail(model: model)
            } else {
                ProblemsPanel(model: model)   // nada selecionado: problemas da lista por tipo, com o que o app faz em cada um
            }
        }
        .navigationSplitViewColumnWidth(min: 300, ideal: 360)
    }

    @ViewBuilder private func content(_ item: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            // A direita: cabecalho em cima, secoes embaixo. Embaixo: o cabecalho e a PRIMEIRA caixa da linha (nada empurra as caixas para baixo).
            if !wide { header(item) }
            SectionsLayout(wide: wide) {
            if wide { group("Skill") { header(item) } }
            sections(item)
            }
        }
    }

    @ViewBuilder private func header(_ item: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
                // Botoes numa linha se couber; senao um embaixo do outro (caixa estreita no painel de baixo).
                ViewThatFits(in: .horizontal) {
                    HStack { skillButtons(item) }
                    VStack(alignment: .leading, spacing: 6) { skillButtons(item) }
                }
                if !item.inDepot { Text("Ligar a outras ferramentas só vale para skills da pasta global (~/.agents/skills).").font(.caption).foregroundStyle(skin.muted) }
                ForEach(["claude-code", "codex"], id: \.self) { fam in
                    if !model.seenBy([item], fam).isEmpty {
                        let off = model.isConfigOff(item, fam), name = Model.configName(fam), file = fam == "codex" ? "config.toml" : "settings.json"
                        HStack {
                            Button { model.setConfigOff([item], family: fam, off: !off) } label: {
                                Label(off ? "Religar no \(name)" : "Desligar só no \(name)", systemImage: off ? "power" : "poweroff")
                            }.disabled(!off && item.isProtected)
                            Text(off ? "Desligada no \(name) (\(file))." : item.isProtected ? "Protegida: libere a proteção para desligar." : "Só o \(name) deixa de usar; arquivos, outras ferramentas e o lock ficam iguais.")
                                .font(.caption).foregroundStyle(off ? skin.warn : skin.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func skillButtons(_ item: CatalogItem) -> some View {
        Button { model.toggleFavorite([item]) } label: { Label(item.favorite ? "Favorita" : "Favoritar", systemImage: item.favorite ? "star.fill" : "star") }
        Button { model.setProtected([item], !item.isProtected) } label: {
            Label(item.isProtected ? "Protegida (liberar)" : "Proteger", systemImage: item.isProtected ? "lock.shield.fill" : "lock.shield")
        }.help("Protegida: nenhuma ação a tira de ferramenta nem a desinstala")
        Button { model.openDoc = Model.ItemGroup(items: [item]) } label: { Label("Ler e corrigir o SKILL.md…", systemImage: "doc.text") }
        if item.inDepot { Button { model.editingTools = Model.ItemGroup(items: [item]) } label: { Label("Ferramentas…", systemImage: "link") } }
    }

    @ViewBuilder private func sections(_ item: CatalogItem) -> some View {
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
                                Text("O que o app faz: \(IssueGuide.appDoes(i.code))").font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                                switch IssueGuide.appFix(i.code) {
                                case .useFolderName, .editDescription:
                                    Button("Corrigir aqui…") { model.openDoc = Model.ItemGroup(items: [item]) }.controlSize(.small)
                                case .links:
                                    Text("Use os botões de atalho acima (reapontar ou remover).").font(.caption2).foregroundStyle(skin.muted)
                                case .manual:
                                    if i.code == "YAML_INVALID" || i.code == "SKILL_MD_UNREADABLE" {
                                        Button("Abrir o SKILL.md") { NSWorkspace.shared.open(URL(fileURLWithPath: item.key).appendingPathComponent("SKILL.md")) }.controlSize(.small)
                                    } else if i.code == "NO_SKILL_MD" {
                                        Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.key)]) }.controlSize(.small)
                                    }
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
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                        // Clique direito: o que fazer com ESTE lugar (antes nao havia acao nenhuma).
                        .contextMenu { exposureMenu(item, tool: e["tool"]?.string ?? "", path: e["path"]?.string ?? "") }
                    }
                }
            }
    }

    @ViewBuilder private func exposureMenu(_ item: CatalogItem, tool: String, path: String) -> some View {
        Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        Button("Copiar caminho") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(path, forType: .string) }
        Divider()
        if tool != "agents" {
            Button("Tirar só de \(tool)…") { model.multiRemovalPreset = [tool]; model.multiRemoval = Model.ItemGroup(items: [item]) }
            if let fam = Model.configFamily(tool) {
                let off = model.isConfigOff(item, fam), name = Model.configName(fam)
                Button(off ? "Religar no \(name)" : "Desligar só no \(name)") { model.setConfigOff([item], family: fam, off: !off) }
            }
            Button("Abrir a página de \(tool)") { model.sidebar = .filter(.tool(tool)) }
            Button("Filtrar a lista: só as vistas por \(tool)") { model.addColumnFilter(.init(column: .tool, value: tool, exclude: false)) }
        } else {
            Text("Pasta global: é a instalação em si (desinstalar fica em “Gerenciar”).")
        }
    }

    // Blocos reutilizados: mesma tipografia e espacamento em toda secao (a inconsistencia vinha de cada tela inventar o seu).
    private func group<C: View>(_ title: String, @ViewBuilder _ body: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(skin.muted).tracking(0.6)
            if wide {
                // Embaixo: TODAS as caixas com a mesma altura fixa; o que nao cabe rola dentro da caixa (uma lista longa nao estica as outras).
                ScrollView {
                    VStack(alignment: .leading, spacing: 8, content: body).padding(12).frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(height: 220)
                .background(skin.panel, in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(alignment: .leading, spacing: 8, content: body)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(skin.panel, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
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
