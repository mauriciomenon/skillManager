import SwiftUI
import SkillCore

// MARK: Sugestoes automaticas: o app olha o disco e mostra o que ele mesmo consegue consertar. Um clique abre UM plano agregado.
struct SuggestionsBanner: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    @State private var open = false   // recolhido por padrao: uma linha; aberto, rola dentro de uma altura limitada (nunca empurra a lista para fora)

    var body: some View {
        if !model.suggestions.isEmpty || model.rebuildPlan != nil {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation(.snappy) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "wand.and.stars").foregroundStyle(skin.accent)
                        Text("Correções automáticas").font(.callout.weight(.semibold))
                        Text("\(model.suggestions.count + (model.rebuildPlan == nil ? 0 : 1))").font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1)
                            .background(skin.accent.opacity(0.18), in: Capsule())
                        Text((model.suggestions.map { "\($0.items.count)" } + (model.rebuildPlan.map { ["lock +\($0.add.count)"] } ?? [])).joined(separator: " · ")).font(.caption).foregroundStyle(skin.muted)
                        Spacer()
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(skin.muted)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if open {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(model.suggestions) { s in
                                HStack(alignment: .center, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.title).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                                        Text(s.detail).font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 8)
                                    Button("Revisar…") { model.propose(s.kind, items: s.items) }.controlSize(.small).buttonStyle(.borderedProminent)
                                }
                            }
                            if let rp = model.rebuildPlan {
                                HStack(alignment: .center, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(rp.base == .create ? "Recriar o lock a partir da evidência (\(rp.add.count) entradas)" : "Reconstruir o lock: \(rp.add.count) entrada(s) conhecida(s) faltam")
                                            .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                                        Text("Só acrescenta o que você aprovar, de skills cuja pasta existe na pasta global. Nada existente é alterado; há backup antes.").font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 8)
                                    Button("Revisar…") { model.rebuilding = Model.RebuildBox(plan: rp) }.controlSize(.small).buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }.frame(maxHeight: 170)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8).background(skin.panel).overlay(alignment: .bottom) { Divider() }
        }
    }
}

// MARK: Barra de filtros + controles de selecao
struct FilterBar: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    @State private var showTools = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { showTools.toggle() } label: { chipLabel("Ferramentas", count: model.criteria.tools.count + (model.criteria.noTool ? 1 : 0), icon: "terminal") }
                    .buttonStyle(.plain).fixedSize()
                    .popover(isPresented: $showTools, arrowEdge: .bottom) { ToolFilterPopover(model: model) }
                menu("Tipo", count: model.criteria.kinds.count, icon: "square.stack") {
                    toggle("Pura", on: model.criteria.kinds.contains(.pure)) { flip(&model.criteria.kinds, .pure, $0) }
                    toggle("De plugin", on: model.criteria.kinds.contains(.plugin)) { flip(&model.criteria.kinds, .plugin, $0) }
                }
                menu("Estado", count: model.criteria.healths.count, icon: "heart.text.square") {
                    ForEach([CatalogItem.Health.ok, .warn, .bad], id: \.self) { h in
                        toggle(h.label, on: model.criteria.healths.contains(h)) { flip(&model.criteria.healths, h, $0) }
                    }
                }
                menu("Origem", count: model.criteria.origin == .any ? 0 : 1, icon: "arrow.triangle.branch") {
                    Picker("Origem", selection: $model.criteria.origin) { ForEach(CatalogCriteria.OriginRule.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.inline)
                }
                if model.criteria.isActive || !model.query.isEmpty || model.sidebar != .filter(.all) {
                    Button { model.clearFilters() } label: { Label("Limpar filtros", systemImage: "xmark.circle.fill").labelStyle(.iconOnly) }
                        .buttonStyle(.plain).foregroundStyle(skin.muted).help("Limpar filtros e busca")
                }
                Spacer()
            }
            HStack(spacing: 8) {
                Button("Selecionar tudo (\(model.visible.count))") {
                    // ⌘A com o cursor num campo de texto (busca, tema...) e "selecionar o texto", como em todo app do Mac (P-16):
                    // o atalho do botao vence o do campo, entao repassa. Clique no botao continua selecionando as skills.
                    if NSApp.currentEvent?.type == .keyDown, let text = NSApp.keyWindow?.firstResponder as? NSText { text.selectAll(nil) }
                    else { model.selectAllVisible() }
                }.disabled(model.visible.isEmpty)
                    .keyboardShortcut("a", modifiers: [.command]).help("Seleciona só o que está visível com os filtros atuais")
                Button("Nenhuma") { model.clearSelection() }.disabled(model.selection.isEmpty)
                Button("Inverter") { model.invertSelection() }.disabled(model.visible.isEmpty)
                Spacer()
                Text(model.selection.isEmpty ? "\(model.visible.count) de \(model.items.count)" : "\(model.selection.count) selecionada(s)")
                    .font(.caption.weight(.medium)).foregroundStyle(model.selection.isEmpty ? skin.muted : skin.accent)
            }.controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).background(skin.bg).overlay(alignment: .bottom) { Divider() }
    }

    private func flip<T: Hashable>(_ set: inout Set<T>, _ v: T, _ on: Bool) { if on { set.insert(v) } else { set.remove(v) } }
    private func toggle(_ t: String, on: Bool, _ set: @escaping @MainActor @Sendable (Bool) -> Void) -> some View {
        Toggle(t, isOn: Binding(get: { on }, set: set))
    }
    private func chipLabel(_ t: String, count: Int, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption); Text(t).font(.callout).lineLimit(1).fixedSize()
            if count > 0 { Text("\(count)").font(.caption2.weight(.bold)).padding(.horizontal, 5).background(skin.accent, in: Capsule()).foregroundStyle(.white) }
            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(skin.muted)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(count > 0 ? skin.accent.opacity(0.14) : skin.panel, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(count > 0 ? skin.accent.opacity(0.5) : skin.muted.opacity(0.25)))
    }
    private func menu<C: View>(_ t: String, count: Int, icon: String, @ViewBuilder _ content: () -> C) -> some View {
        Menu { content() } label: { chipLabel(t, count: count, icon: icon) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

/// Filtro por ferramenta: busca, "todas / nenhuma / inverter" (sobre o que a busca mostra) e "sem nenhuma ferramenta".
struct ToolFilterPopover: View {
    @Bindable var model: Model
    @State private var search = ""
    @Environment(\.skin) private var skin

    private var counts: [String: Int] {
        var c: [String: Int] = [:]
        for i in model.items { for t in i.activeHarnesses { c[t, default: 0] += 1 } }
        return c
    }
    private var shown: [String] {
        let all = model.tools
        return search.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Buscar ferramenta", text: $search).textFieldStyle(.roundedBorder)
            HStack {
                Button("Todas") { model.criteria.tools.formUnion(shown) }
                Button("Nenhuma") { model.criteria.tools.subtract(shown) }
                Button("Inverter") { let s = Set(shown); model.criteria.tools = model.criteria.tools.symmetricDifference(s) }
                Spacer()
            }.controlSize(.small)
            Toggle(isOn: $model.criteria.noTool) {
                HStack { Text("Sem nenhuma ferramenta"); Spacer(); Text("\(model.items.filter { $0.harnesses.isEmpty }.count)").foregroundStyle(skin.muted).monospacedDigit() }
            }.help("Skills que só existem na pasta global e nenhuma ferramenta usa")
            Divider()
            let c = counts
            List(shown, id: \.self) { t in
                Toggle(isOn: Binding(get: { model.criteria.tools.contains(t) }, set: { if $0 { model.criteria.tools.insert(t) } else { model.criteria.tools.remove(t) } })) {
                    HStack { Text(t); Spacer(); Text("\(c[t] ?? 0)").foregroundStyle(skin.muted).monospacedDigit() }
                }
            }.listStyle(.plain).frame(height: 260)
            Text("\(model.criteria.tools.count) ferramenta(s) marcada(s): mostra skills vistas por qualquer uma.").font(.caption).foregroundStyle(skin.muted)
        }
        .padding(12).frame(width: 320)
    }
}

// MARK: Painel quando ha VARIAS selecionadas: acoes em massa, cada uma com a contagem do que ela realmente alcanca
struct BulkDetail: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin

    var body: some View {
        let sel = model.selectedItems
        let broken = sel.filter(\.broken)
        let misplaced = sel.filter { !$0.misplacedTools.isEmpty }
        let restorable = broken.filter { model.lost[$0.dir]?.contains { $0.verified && $0.expectedHash != nil } == true }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(sel.count) skills selecionadas").font(.title2.weight(.semibold))
                Text("\(broken.count) com link quebrado · \(sel.filter { $0.health != .ok }.count) com problema · \(sel.filter { $0.restrictedTo != nil }.count) restritas")
                    .font(.callout).foregroundStyle(skin.muted)
                VStack(alignment: .leading, spacing: 8) {
                    action("Grade skills × ferramentas… (\(sel.count))", icon: "square.grid.3x3", enabled: !sel.isEmpty) { model.gridItems = Model.ItemGroup(items: sel) }
                    // primeira dupla de "mesmo nome, conteudo diferente" na selecao: comparar o SKILL.md das duas
                    if let pair = IssueGuide.sameNameDifferentContent(sel).first.map({ Array($0.items.prefix(2)) }), pair.count == 2 {
                        action("Comparar as cópias de “\(pair[0].name)”…", icon: "square.split.2x1", enabled: true) { model.comparing = Model.ItemGroup(items: pair) }
                    }
                    action("Tirar de ferramentas… (só delas)", icon: "minus.circle", enabled: !sel.isEmpty, destructive: true) { model.multiRemoval = Model.ItemGroup(items: sel) }
                    // Claude e Codex sempre; as outras so se alguma selecionada e vista por ela (sem lista de 16 botoes apagados)
                    ForEach(Model.configFamilies.filter { $0 == "claude-code" || $0 == "codex" || !model.seenBy(sel, $0).isEmpty }, id: \.self) { fam in
                        let seen = model.seenBy(sel, fam), name = Model.configName(fam)
                        let off = seen.filter { model.isConfigOff($0, fam) }
                        let on = seen.filter { !model.isConfigOff($0, fam) && !$0.isProtected }
                        action("Desligar só no \(name) (\(on.count))", icon: "poweroff", enabled: !on.isEmpty) { model.setConfigOff(on, family: fam, off: true) }
                        action("Religar no \(name) (\(off.count))", icon: "power", enabled: !off.isEmpty) { model.setConfigOff(off, family: fam, off: false) }
                    }
                    action(sel.allSatisfy(\.favorite) ? "Tirar das favoritas" : "Favoritar (\(sel.count))", icon: "star", enabled: true) { model.toggleFavorite(sel) }
                    action(sel.allSatisfy(\.isProtected) ? "Liberar proteção (\(sel.count))" : "Proteger (\(sel.count))", icon: "lock.shield", enabled: true) { model.setProtected(sel, !sel.allSatisfy(\.isProtected)) }
                    Divider()
                    action("Restringir a ferramentas…", icon: "lock", enabled: !sel.isEmpty) { model.editingRestriction = Model.ItemGroup(items: sel) }
                    action("Definir tema…", icon: "tag", enabled: !sel.isEmpty) { model.editingTheme = Model.ItemGroup(items: sel) }
                    Divider()
                    action("Restaurar cópias verificadas (\(restorable.count))", icon: "arrow.uturn.backward.circle", enabled: !restorable.isEmpty) { model.propose(.restoreVerified, items: restorable) }
                    action("Reapontar links quebrados (\(broken.count))", icon: "link", enabled: !broken.isEmpty) { model.propose(.repairLinks, items: broken) }
                    action("Remover links quebrados (\(broken.count))", icon: "link.badge.plus", enabled: !broken.isEmpty, destructive: true) { model.propose(.removeDeadLinks, items: broken) }
                    action("Remover links fora da regra (\(misplaced.count))", icon: "exclamationmark.lock", enabled: !misplaced.isEmpty, destructive: true) { model.propose(.removeMisplaced, items: misplaced) }
                    Divider()
                    let targets = Model.cliTargets(sel), managed = targets.filter { $0.origin != nil }
                    action("Atualizar pelo CLI (\(managed.count))", icon: "arrow.triangle.2.circlepath", enabled: !managed.isEmpty && !model.running) { model.updateSkills(managed) }
                    action("Desinstalar de TODAS as ferramentas (\(targets.count))", icon: "trash", enabled: !targets.isEmpty && !model.running, destructive: true) { model.removeSkills(targets) }
                    Divider()
                    action("Limpar seleção", icon: "xmark.circle", enabled: true) { model.clearSelection() }
                }
                Text("Toda ação que mexe em disco mostra o plano antes e pode ser desfeita. Só links são alterados.").font(.caption).foregroundStyle(skin.muted)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func action(_ t: String, icon: String, enabled: Bool, destructive: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : nil, action: run) {
            Label(t, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
        }.disabled(!enabled).controlSize(.large)
    }
}

struct ThemeSheet: View {
    let model: Model
    let group: [CatalogItem]
    @State private var text = ""
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(group.count == 1 ? "Tema de “\(group[0].name)”" : "Tema para \(group.count) skills").font(.title3.weight(.semibold))
            TextField("Nome do tema (ex.: segurança, swift, git)", text: $text).textFieldStyle(.roundedBorder).onSubmit(save)
            if !model.themes.isEmpty {
                Text("Já existem").font(.caption).foregroundStyle(skin.muted)
                FlowTags(tags: model.themes) { text = $0 }
            }
            HStack {
                Button("Remover tema", role: .destructive) { model.setTheme(group, nil); dismiss() }
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salvar", action: save).keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 420).modifier(Themed(skin: skin))
    }
    private func save() {
        // Enter no campo vazio (onSubmit) pulava o "Salvar" desabilitado e APAGAVA o tema; remover e so pelo botao "Remover tema"
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.setTheme(group, text); dismiss()
    }
}

/// Etiquetas que quebram linha (sem lib): clicar preenche o campo.
struct FlowTags: View {
    let tags: [String]
    let pick: (String) -> Void
    @Environment(\.skin) private var skin
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(tags, id: \.self) { t in
                    Button(t) { pick(t) }.buttonStyle(.plain).font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(skin.panel, in: Capsule()).overlay(Capsule().strokeBorder(skin.muted.opacity(0.25)))
                }
            }
        }.frame(maxHeight: 90)
    }
}
