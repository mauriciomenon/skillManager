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
                .width(min: 170, ideal: 240).customizationID("name").disabledCustomizationBehavior(.visibility)
            TableColumn("Estado", value: \.health) { item in
                Text(item.healthTitle).font(.callout).tinted(health: item.health).lineLimit(1)
                    .help(item.topIssue.map { IssueGuide.guide($0).impact } ?? "Sem avisos")
            }.width(min: 130, ideal: 170).customizationID("health")
            TableColumn("Origem", value: \.provenanceLabel) { item in
                Text(item.broken ? "—" : item.provenanceLabel).font(.callout).lineLimit(1).truncationMode(.tail).tinted(.fg).help(item.broken ? "" : item.provenanceLabel)
            }.width(min: 200, ideal: 270).customizationID("origin")
            TableColumn("Ferramentas", value: \.harnessCount) { item in
                HStack(spacing: 6) { Text("\(item.harnessCount)").font(.callout.monospacedDigit()).tinted(.fg).frame(minWidth: 24, alignment: .trailing); ToolChips(tools: item.harnesses, max: 1) }
            }.width(min: 130, ideal: 180).customizationID("tools")
            TableColumn("Tipo", value: \.kindLabel) { item in Text(item.kindLabel).font(.callout).tinted(.fg) }
                .width(min: 70, ideal: 90).customizationID("kind").defaultVisibility(.hidden)
            TableColumn("Tema", value: \.themeLabel) { item in Text(item.theme ?? "—").font(.callout).tinted(.fg).lineLimit(1) }
                .width(min: 70, ideal: 110).customizationID("theme").defaultVisibility(.hidden)
            TableColumn("Cópias", value: \.realCopies) { item in Text("\(item.realCopies)").font(.callout.monospacedDigit()).tinted(.fg) }
                .width(min: 50, ideal: 60).customizationID("copies").defaultVisibility(.hidden)
            TableColumn("Projetos", value: \.projectCount) { item in
                Text(item.projects.isEmpty ? "—" : item.projects.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "))
                    .font(.callout).tinted(.fg).lineLimit(1).help(item.projects.joined(separator: "\n"))
            }.width(min: 80, ideal: 140).customizationID("projects").defaultVisibility(.hidden)
            TableColumn("Tokens", value: \.contextTokens) { item in
                Text("~\(item.contextTokens)").font(.callout.monospacedDigit()).tinted(item.contextTokens > 100 ? .warn : .fg)
                    .help("Estimativa do que nome + descrição custam em TODA sessão da ferramenta")
            }.width(min: 60, ideal: 70).customizationID("tokens").defaultVisibility(.hidden)
            // Descricao por ULTIMO e flexivel: ocupa o que sobra, sem empurrar as colunas importantes para fora da tela.
            TableColumn("Descrição", value: \.description) { item in
                Text(item.description.isEmpty ? "—" : item.description).font(.callout).tinted(.muted).lineLimit(2).help(item.description)
            }.width(min: 160, ideal: 360).customizationID("description")
        } rows: {
            if model.grouping == .none {
                ForEach(model.visible) { TableRow($0) }      // sem Section: senao sobra uma linha de cabecalho vazia
            } else {
                ForEach(groups, id: \.title) { g in
                    Section { ForEach(g.items) { TableRow($0) } } header: { Text("\(g.title) (\(g.items.count))").font(.callout.weight(.semibold)) }
                }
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
            Image(systemName: item.broken ? "link.badge.plus" : item.health == .ok ? "circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption).tinted(health: item.health == .ok ? .ok : item.health).frame(width: 14)
            Text(item.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle).tinted(.fg)
            if item.realCopies > 1 { Text("×\(item.realCopies)").font(.caption.monospacedDigit()).tinted(.muted).help("\(item.realCopies) cópias idênticas desta skill") }
            if item.restrictedTo != nil { Image(systemName: "lock.fill").font(.caption2).tinted(.muted) }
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
        HStack(spacing: 10) {
            Picker("Agrupar por", selection: $model.grouping) {
                ForEach(Grouping.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.menu).fixedSize()
            Button { name = ""; naming = true } label: { Label("Salvar visão…", systemImage: "square.and.arrow.down") }
                .help("Guarda o filtro da lateral, os filtros, a busca e o agrupamento com um nome")
            Picker("Busca", selection: $model.useRegex) {
                Text("Aproximada").tag(false); Text("Regex").tag(true)
            }.pickerStyle(.segmented).fixedSize().help("Aproximada tolera erros de digitação no nome; Regex aceita expressão regular")
            if model.useRegex {
                if model.regexError { Text("regex inválida").font(.caption).foregroundStyle(.red) }
            } else {
                Text("Tolerância").font(.caption).foregroundStyle(.secondary)
                Slider(value: $model.fuzziness, in: 0...1).frame(width: 90)
                    .help("0 = só nomes quase exatos; 1 = aceita letras faltando e fora de ordem")
            }
            Toggle("Buscar no conteúdo do SKILL.md", isOn: $model.searchBody)
                .toggleStyle(.checkbox).help("A busca do topo também procura no texto inteiro de cada SKILL.md, não só no nome e na descrição")
            if model.searchBody {
                if model.bodySearching { ProgressView().controlSize(.mini) }
                else if model.bodyUnreadable > 0 { Text("\(model.bodyUnreadable) SKILL.md ilegíveis").font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            Text("Colunas: clique direito no cabeçalho").font(.caption).foregroundStyle(.secondary)
        }
        .controlSize(.small).padding(.horizontal, 12).padding(.vertical, 4)
        .alert("Salvar visão", isPresented: $naming) {
            TextField("Nome", text: $name)
            Button("Salvar") { model.saveCurrentView(named: name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Mesmo nome substitui a visão anterior.") }
    }
}
