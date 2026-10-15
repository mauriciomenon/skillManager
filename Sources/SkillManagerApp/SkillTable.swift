import SwiftUI
import SkillCore

/// Campos so para as colunas opcionais (precisam ser Comparable para ordenar pelo cabecalho).
extension CatalogItem {
    var kindLabel: String { kind == .plugin ? "Plugin" : "Skill solta" }
    var themeLabel: String { theme ?? "" }
    var projectCount: Int { projects.count }
    var contextTokens: Int { Budget.tokens(name: name, description: description) }
}

/// Tabela de skills. Colunas: clique direito no cabecalho mostra/esconde, arrastar reordena; a escolha fica salva (UserDefaults:
/// e preferencia de tela, nao estado do app). Com "Agrupar por", as linhas vem em secoes.
struct SkillTable: View {
    @Bindable var model: Model
    @AppStorage("tableColumns") private var columnsData = Data()
    @State private var columns = TableColumnCustomization<CatalogItem>()

    var body: some View {
        let groups = model.grouping == .none ? [] : model.grouping.groups(model.visible)
        Table(of: CatalogItem.self, selection: $model.selection, sortOrder: $model.sortOrder, columnCustomization: $columns) {
            TableColumn("Nome", value: \.name) { item in NameCell(item: item) { model.toggleFavorite([item]) } }
                .width(min: 60, ideal: 240).customizationID("name").disabledCustomizationBehavior(.visibility)
            TableColumn("Estado", value: \.health) { item in
                Text(item.healthTitle).font(.callout).tinted(.muted).lineLimit(1)
                    .help(item.topIssue.map { IssueGuide.guide($0).impact } ?? "Sem avisos")
            }.width(min: 30, ideal: 170).customizationID("health")
            TableColumn("Origem", value: \.provenanceLabel) { item in
                Text(item.broken ? "—" : item.provenanceLabel).font(.callout).lineLimit(1).truncationMode(.tail).tinted(.fg).help(item.broken ? "" : item.provenanceLabel)
            }.width(min: 30, ideal: 270).customizationID("origin")
            TableColumn("Ferramentas", value: \.harnessCount) { item in
                HStack(spacing: 6) { Text("\(item.harnessCount)").font(.callout.monospacedDigit()).tinted(.fg).frame(minWidth: 24, alignment: .trailing); ToolChips(tools: item.harnesses, off: item.configOff) }
            }.width(min: 30, ideal: 180).customizationID("tools")
            TableColumn("Tipo", value: \.kindLabel) { item in Text(item.kindLabel).font(.callout).tinted(.fg) }
                .width(min: 30, ideal: 90).customizationID("kind").defaultVisibility(.hidden)
            TableColumn("Tema", value: \.themeLabel) { item in Text(item.theme ?? "—").font(.callout).tinted(.fg).lineLimit(1) }
                .width(min: 30, ideal: 110).customizationID("theme").defaultVisibility(.hidden)
            TableColumn("Cópias", value: \.realCopies) { item in Text("\(item.realCopies)").font(.callout.monospacedDigit()).tinted(.fg) }
                .width(min: 24, ideal: 60).customizationID("copies").defaultVisibility(.hidden)
            TableColumn("Projetos", value: \.projectCount) { item in
                Text(item.projects.isEmpty ? "—" : item.projects.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "))
                    .font(.callout).tinted(.fg).lineLimit(1).help(item.projects.joined(separator: "\n"))
            }.width(min: 30, ideal: 140).customizationID("projects").defaultVisibility(.hidden)
            TableColumn("Tokens", value: \.contextTokens) { item in
                Text("~\(item.contextTokens)").font(.callout.monospacedDigit()).tinted(.fg)
                    .help("Estimativa do que nome + descrição custam em TODA sessão da ferramenta")
            }.width(min: 24, ideal: 70).customizationID("tokens").defaultVisibility(.hidden)
            // Descricao por ULTIMO e flexivel: ocupa o que sobra, sem empurrar as colunas importantes para fora da tela.
            TableColumn("Descrição", value: \.description) { item in
                Text(item.description.isEmpty ? "—" : item.description).font(.callout).tinted(.muted).lineLimit(1).truncationMode(.tail).help(item.description)   // 1 linha: altura igual em todas
            }.width(min: 30, ideal: 360).customizationID("description")
        } rows: {
            if model.grouping == .none {
                ForEach(model.visible) { TableRow($0) }      // sem Section: senao sobra uma linha de cabecalho vazia
            } else {
                ForEach(groups, id: \.title) { g in
                    Section { ForEach(g.items) { TableRow($0) } } header: { Text("\(g.title) (\(g.items.count))").font(.callout.weight(.semibold)) }
                }
            }
        }
        // Clique direito numa linha: filtrar/excluir pelo valor de cada coluna (Access), favoritar, tirar de ferramentas, desligar no Claude.
        .contextMenu(forSelectionType: CatalogItem.ID.self) { ids in
            let picked = model.items.filter { ids.contains($0.id) }
            if let i = picked.first {
                ForEach(ColumnFilter.Column.allCases, id: \.self) { c in
                    let vals = ColumnFilter.values(c, i)
                    if c == .tool {
                        Menu("Ferramenta…") {
                            ForEach(vals, id: \.self) { v in
                                Button("Só as vistas por \(v)") { model.addColumnFilter(.init(column: c, value: v, exclude: false)) }
                                Button("Sem as vistas por \(v)") { model.addColumnFilter(.init(column: c, value: v, exclude: true)) }
                            }
                        }
                    } else if let v = vals.first {
                        Button("Filtrar: \(c.label) = \(v)") { model.addColumnFilter(.init(column: c, value: v, exclude: false)) }
                        Button("Excluir: \(c.label) = \(v)") { model.addColumnFilter(.init(column: c, value: v, exclude: true)) }
                    }
                }
                Divider()
                Button(picked.allSatisfy(\.favorite) ? "Tirar das favoritas" : "Favoritar") { model.toggleFavorite(picked) }
                Button("Tirar de ferramentas…") { model.multiRemoval = Model.ItemGroup(items: picked) }
                ForEach(Model.configFamilies, id: \.self) { fam in
                    let seen = model.seenBy(picked, fam), name = Model.configName(fam)
                    let off = seen.filter { model.isConfigOff($0, fam) }
                    if seen.count > off.count { Button("Desligar só no \(name) (\(seen.count - off.count))") { model.setConfigOff(seen, family: fam, off: true) } }
                    if !off.isEmpty { Button("Religar no \(name) (\(off.count))") { model.setConfigOff(off, family: fam, off: false) } }
                }
                if picked.count == 1 { Button("Ler e corrigir o SKILL.md…") { model.openDoc = Model.ItemGroup(items: picked) }; AIPromptMenu(model: model, item: i) }
            }
        }
        .onAppear { if let c = try? JSONDecoder().decode(TableColumnCustomization<CatalogItem>.self, from: columnsData) { columns = c } }   // preferencia de tela: invalida = padrao
        .onChange(of: columns) { _, c in if let d = try? JSONEncoder().encode(c) { columnsData = d } }
    }
}

private struct NameCell: View {
    let item: CatalogItem
    let toggleFavorite: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggleFavorite) {
                Image(systemName: item.favorite ? "star.fill" : "star").font(.caption)
                    .foregroundStyle(item.favorite ? Color.yellow : Color.secondary.opacity(0.35))
            }.buttonStyle(.plain).help(item.favorite ? "Tirar das favoritas" : "Marcar como favorita")
            // bolinha pastel em coluna fixa (mesma da interface nova); sem icone de alerta colorido (pedido do usuario)
            Circle().fill(NewSkillsTab.dot(item)).frame(width: 8, height: 8).frame(width: 14).help(item.healthTitle)
            Text(item.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle).tinted(.fg)
            if item.realCopies > 1 { Text("×\(item.realCopies)").font(.caption.monospacedDigit()).tinted(.muted).help("\(item.realCopies) cópias idênticas desta skill") }
            if item.restrictedTo != nil { Image(systemName: "lock.fill").font(.caption2).tinted(.muted) }
            if item.isProtected { Image(systemName: "lock.shield.fill").font(.caption2).tinted(.accent).help("Protegida: nenhuma ação a tira") }
            if item.verified { Image(systemName: "checkmark.seal.fill").font(.caption2).tinted(.ok).help("Conteúdo confere com o registro do npx skills") }
        }
    }
}

/// Linha acima da tabela: agrupar e salvar a visao atual.
struct ViewBar: View {
    @Bindable var model: Model
    @State private var naming = false
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
        // Linha 1: busca. Linha 2: visao. Cada controle com tamanho fixo: em janela estreita nada quebra palavra por palavra.
        HStack(spacing: 10) {
            // Busca DESTA lista (antes so havia o campo no canto da barra de titulo).
            TextField(model.useRegex ? "Regex (nome, descrição, origem…)" : "Buscar nesta lista", text: $model.query)
                .textFieldStyle(.roundedBorder).frame(minWidth: 140, idealWidth: 260, maxWidth: 360)
            Picker("Busca", selection: $model.useRegex) {
                Text("Aproximada").tag(false); Text("Regex").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize().help("Aproximada tolera erros de digitação no nome; Regex aceita expressão regular")
            if model.useRegex {
                if model.regexError { Text("regex inválida").font(.caption).foregroundStyle(.red) }
            } else {
                Text("Tolerância").font(.caption).foregroundStyle(.secondary).fixedSize()
                Slider(value: $model.fuzziness, in: 0...1).frame(width: 90)
                    .help("0 = só nomes quase exatos; 1 = aceita letras faltando e fora de ordem")
            }
            Toggle("No conteúdo", isOn: $model.searchBody)
                .toggleStyle(.checkbox).fixedSize().help("Procura também no texto inteiro de cada SKILL.md, não só no nome e na descrição")
            if model.searchBody {
                if model.bodySearching { ProgressView().controlSize(.mini) }
                else if model.bodyUnreadable > 0 { Text("\(model.bodyUnreadable) SKILL.md ilegíveis").font(.caption).foregroundStyle(.orange).fixedSize() }
            }
            Spacer(minLength: 0)
        }
        HStack(spacing: 10) {
            Picker("Agrupar por", selection: $model.grouping) {
                ForEach(Grouping.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.menu).frame(width: 170)
            Button { name = ""; naming = true } label: { Label("Salvar visão…", systemImage: "square.and.arrow.down") }
                .fixedSize().help("Guarda o filtro da lateral, os filtros, a busca e o agrupamento com um nome")
            Spacer(minLength: 0)
            Text("Clique direito: no cabeçalho escolhe colunas; na linha filtra pelo valor").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        }
        if !model.columnFilters.isEmpty {
            HStack(spacing: 6) {
                ForEach(model.columnFilters) { f in
                    Button { model.columnFilters.removeAll { $0 == f } } label: {
                        Label(f.label, systemImage: "xmark.circle.fill").font(.caption).lineLimit(1)
                    }.buttonStyle(.bordered).help("Clique para tirar este filtro")
                }
                Button("Limpar filtros de coluna") { model.columnFilters = [] }.font(.caption)
                Spacer()
            }
        }
        }
        .controlSize(.small).padding(.horizontal, 12).padding(.vertical, 4)
        .alert("Salvar visão", isPresented: $naming) {
            TextField("Nome", text: $name)
            Button("Salvar") { model.saveCurrentView(named: name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Mesmo nome substitui a visão anterior.") }
    }
}
