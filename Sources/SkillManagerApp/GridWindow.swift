import SwiftUI
import SkillCore

/// Grade global em JANELA PROPRIA: uma linha por skill, uma coluna por ferramenta. Clicar marca o estado desejado; nada muda
/// ate "Aplicar" (config Claude/Codex com backup; atalhos viram UMA proposta com aprovacao e "Desfazer ultimo" na janela principal).
///
/// Desempenho (660 skills x 70 ferramentas = ~46 mil celulas): cada LINHA e um unico `Canvas` (nao 70 botoes com dica e moldura),
/// o estado atual das celulas e calculado UMA vez ao abrir, e o clique vira coluna pela posicao. So as linhas visiveis existem.
struct GridWindow: View {
    let model: Model
    let items: [CatalogItem]
    @Environment(\.skin) private var skin
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var wanted: [String: [String: ToolGrid.Want]] = [:]
    @State private var direct: Set<String> = []
    @State private var search = ""
    @State private var tools: [String] = []
    @State private var now: [String: [ToolGrid.Cell]] = [:]     // item.key -> estado atual por coluna (mesma ordem de `tools`)
    @State private var plan = ToolGrid.Plan()
    /// Ferramentas favoritas: SO EXIBICAO (colunas da grade e exportacao). Nao muda contagem, filtro, scan nem nada no disco.
    @AppStorage("grid.favoriteTools") private var favRaw = ""
    @AppStorage("grid.favoritesByDefault") private var favoritesByDefault = false
    @State private var onlyFavorites = false
    @State private var editingFavorites = false
    @State private var exportError: String?
    private var favorites: Set<String> { Set(favRaw.split(separator: "\n").map(String.init)) }

    private let nameWidth: CGFloat = 240, cellWidth: CGFloat = 26, rowHeight: CGFloat = 22, headerHeight: CGFloat = 120
    private var rows: [CatalogItem] { search.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(search) } }
    /// Colunas na tela (indices em `tools`): todas, ou so as favoritas (sem favoritas marcadas = todas).
    private var cols: [Int] {
        let f = favorites
        return onlyFavorites && !f.isEmpty ? tools.indices.filter { f.contains(tools[$0]) } : Array(tools.indices)
    }
    private var gridWidth: CGFloat { CGFloat(cols.count) * cellWidth }
    /// Nome inclinado a -60 graus avanca para a DIREITA da propria coluna (ate headerHeight/tan 60): sem esta folga o Canvas cortava
    /// os nomes das ultimas colunas.
    private var labelOverhang: CGFloat { headerHeight / tan(.pi / 3) + 8 }
    private var contentWidth: CGFloat { nameWidth + gridWidth + labelOverhang }

    private func set(_ i: CatalogItem, _ col: Int, _ w: ToolGrid.Want) {
        guard let c = now[i.key]?[col] else { return }
        let t = tools[col]
        if w == ToolGrid.want(c) { wanted[i.key]?[t] = nil; if wanted[i.key]?.isEmpty == true { wanted[i.key] = nil } }
        else { wanted[i.key, default: [:]][t] = w }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cada clique avança: ligada → desligada na config (com backup) → removida → ligada. Remover tira o atalho; cópia ou pasta própria vai para o lixo do app (Application Support/SkillManager/trash, com diário) — dá para devolver com “Desfazer último”. Onde a ferramenta lê a pasta global direto, só dá para desligar na config. Nada muda até “Aplicar”. Clique direito no nome da skill ou da ferramenta: linha ou coluna inteira.")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                TextField("Filtrar skills", text: $search).textFieldStyle(.roundedBorder).frame(width: 240)
                legend("checkmark.circle.fill", skin.ok, "ligada")
                legend("power", skin.warn, "desligada na config")
                legend("exclamationmark.triangle.fill", skin.bad, "fora da restrição")
                legend("circle", skin.muted, "não vê")
                legend("checkmark.circle", skin.accent, "ligar")
                legend("power.circle", skin.accent, "desligar")
                legend("trash.circle", skin.accent, "remover")
                Spacer()
                Text("\(rows.count) skills · \(tools.count) ferramentas").font(.caption).foregroundStyle(skin.muted)
            }.controlSize(.small)
            grid
            footer
        }
        .padding(16)
        .frame(minWidth: 900, minHeight: 500)
        .onAppear(perform: prepare)
        .task { direct = await model.directTools(); plan = ToolGrid.plan(items, wanted: wanted, direct: direct) }
        .onChange(of: wanted) { _, w in plan = ToolGrid.plan(items, wanted: w, direct: direct) }   // so quando muda, nao a cada desenho
    }

    private func prepare() {
        // TODAS as ferramentas do catalogo (nao so as das skills abertas): senao nao da para ligar uma skill numa ferramenta nova
        tools = Array(Set(items.flatMap(\.harnesses)).union(model.tools)).sorted()
        onlyFavorites = favoritesByDefault && !favorites.isEmpty
        var m: [String: [ToolGrid.Cell]] = [:]
        for i in items { m[i.key] = tools.map { ToolGrid.cell(i, $0) } }
        now = m
    }

    private var footer: some View {
        HStack {
            Picker("Exibir", selection: $onlyFavorites) {
                Text("Todas as ferramentas (\(tools.count))").tag(false)
                Text("Só favoritas (\(favorites.intersection(tools).count))").tag(true)
            }.pickerStyle(.segmented).fixedSize().disabled(favorites.isEmpty && !onlyFavorites)
            Button { editingFavorites = true } label: { Label("Favoritas…", systemImage: "star") }
                .popover(isPresented: $editingFavorites, arrowEdge: .top) { favoritesEditor }
            Menu {
                ForEach(GridExport.Format.allCases, id: \.self) { f in Button(f.rawValue.uppercased()) { export(f) } }
            } label: { Label("Exportar", systemImage: "square.and.arrow.up") }.fixedSize()
                .help("Exporta as skills e ferramentas mostradas (filtro e favoritas valem)")
            if let e = exportError { Text(e).font(.caption).foregroundStyle(skin.bad).lineLimit(1) }
            // marcacoes em skills que o filtro esconde TAMBEM serao aplicadas: dizer, para nao surpreender
            let shownKeys = Set(rows.map(\.key)), hidden = wanted.keys.filter { !shownKeys.contains($0) }.count
            if hidden > 0 {
                Text("\(hidden) skill(s) marcadas estão fora do filtro").font(.caption).foregroundStyle(skin.warn)
                Button("Desmarcar essas") { for k in wanted.keys where !shownKeys.contains(k) { wanted[k] = nil } }.controlSize(.small)
            }
            if !plan.refused.isEmpty {
                Text("Não dá: " + plan.refused.prefix(3).joined(separator: " · ") + (plan.refused.count > 3 ? " · e mais \(plan.refused.count - 3)" : ""))
                    .font(.caption).foregroundStyle(skin.warn).lineLimit(2)
            }
            Spacer()
            Text("Ligar: \(plan.links.values.reduce(0) { $0 + $1.count }) · config: \(plan.configOff.values.reduce(0) { $0 + $1.count }) desligar, \(plan.configOn.values.reduce(0) { $0 + $1.count }) religar · remover: \(plan.removals.values.reduce(0) { $0 + $1.count })")
                .font(.callout.monospacedDigit())
            Button("Limpar marcações") { wanted = [:] }.disabled(wanted.isEmpty)
            Button("Fechar") { dismissWindow(id: "grid") }.keyboardShortcut(.cancelAction)
            Button("Aplicar (\(plan.count))") { model.applyGrid(plan); wanted = [:]; dismissWindow(id: "grid") }
                .keyboardShortcut(.defaultAction).disabled(plan.isEmpty)
        }
    }

    /// Escolha das favoritas e da exibicao padrao. So muda o que a grade MOSTRA.
    private var favoritesEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ferramentas favoritas").font(.headline)
            Text("Só muda o que a grade mostra e exporta. Contagens, filtros e o disco não mudam.").font(.caption).foregroundStyle(skin.muted)
            Toggle("Abrir mostrando só as favoritas", isOn: $favoritesByDefault).toggleStyle(.checkbox)
            HStack {
                Button("Marcar as com skills ligadas") { favRaw = tools.filter { t in items.contains { ToolGrid.isOn($0, t) } }.joined(separator: "\n") }
                Button("Limpar") { favRaw = "" }
            }.controlSize(.small)
            List(tools, id: \.self) { t in
                Toggle(t, isOn: Binding(get: { favorites.contains(t) }, set: { on in
                    var f = favorites; if on { f.insert(t) } else { f.remove(t) }
                    favRaw = f.sorted().joined(separator: "\n")
                }))
            }.frame(width: 280, height: 360)
        }.padding(14)
    }

    /// Salva o que esta NA TELA (linhas do filtro, colunas exibidas). Erro de escrita aparece no rodape.
    private func export(_ f: GridExport.Format) {
        exportError = nil
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "skills-ferramentas.\(f.rawValue)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try GridExport.render(rows, tools: cols.map { tools[$0] }, as: f).write(to: url, options: .atomic) }
        catch { exportError = "exportação falhou: \(error.localizedDescription)" }
    }

    private func legend(_ icon: String, _ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Image(systemName: icon).foregroundStyle(c); Text(t).font(.caption) }
    }

    private var grid: some View {
        // Eixos SEPARADOS: numa ScrollView 2D a LazyVStack criava as 669 linhas de uma vez (+220 MB). Vertical dentro da
        // horizontal = so as linhas visiveis existem, e o cabecalho fica parado no topo sem pinnedViews.
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                header
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { i in row(i) }
                    }
                }
            }
            .frame(width: contentWidth, alignment: .leading)
        }
        .defaultScrollAnchor(.leading)   // sem isto abria rolada para o meio e escondia a coluna dos nomes
        .background(skin.panel).clipShape(RoundedRectangle(cornerRadius: 6))
    }

    /// Nomes das ferramentas inclinados, num unico Canvas. Clique direito: menu da coluna sob o ponteiro.
    private var header: some View {
        HStack(spacing: 0) {
            Text("Skill").font(.caption.weight(.semibold)).padding(.leading, 8).frame(width: nameWidth, height: headerHeight, alignment: .bottomLeading)
            ForEach(cols, id: \.self) { col in
                let t = tools[col]
                Color.clear.frame(width: cellWidth, height: headerHeight).contentShape(Rectangle())
                    .contextMenu {
                        Button("Ligar \(t) nas \(rows.count) skills mostradas") { for i in rows { set(i, col, .on) } }
                        Button("Desligar na config de \(t) nas \(rows.count) skills mostradas") { for i in rows { set(i, col, .off) } }
                        Button("Remover de \(t) nas \(rows.count) skills mostradas") { for i in rows { set(i, col, .removed) } }
                        Button("Voltar a coluna ao estado atual") { for i in rows { wanted[i.key]?[t] = nil } }
                    }
            }
        }
        .frame(width: contentWidth, alignment: .leading)   // o Canvas do fundo ganha a folga dos nomes inclinados
        .background {
            Canvas { ctx, size in
                for (pos, col) in cols.enumerated() {
                    let t = tools[col]
                    var c = ctx
                    c.translateBy(x: nameWidth + CGFloat(pos) * cellWidth + cellWidth / 2, y: size.height - 6)
                    c.rotate(by: .degrees(-60))
                    c.draw(Text(t).font(.caption2).foregroundStyle(direct.contains(t) ? skin.accent : skin.fg), at: .zero, anchor: .leading)
                }
            }
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private func row(_ i: CatalogItem) -> some View {
        let cells = now[i.key] ?? [], w = wanted[i.key] ?? [:]
        return HStack(spacing: 0) {
            HStack(spacing: 4) {
                if i.isProtected { Image(systemName: "lock.shield").font(.caption2).foregroundStyle(skin.muted) }
                Text(i.name).font(.callout).lineLimit(1).truncationMode(.middle)
            }
            .padding(.leading, 8).frame(width: nameWidth, alignment: .leading).contentShape(Rectangle())
            .contextMenu {
                Button("Ligar em todas as ferramentas mostradas (onde dá)") { for c in cols { set(i, c, .on) } }
                Button("Desligar na config em todas as mostradas") { for c in cols { set(i, c, .off) } }
                Button("Remover de todas as mostradas") { for c in cols { set(i, c, .removed) } }
                Button("Voltar a linha ao estado atual") { wanted[i.key] = nil }
            }
            Canvas { ctx, _ in
                for (pos, col) in cols.enumerated() where cells.indices.contains(col) {
                    let c = cells[col]
                    let mark = w[tools[col]], changed = mark.map { $0 != ToolGrid.want(c) } ?? false
                    let (name, color) = changed ? (mark == .on ? "checkmark.circle" : mark == .off ? "power.circle" : "trash.circle", skin.accent) : look(c)
                    let center = CGPoint(x: CGFloat(pos) * cellWidth + cellWidth / 2, y: rowHeight / 2)
                    var img = ctx.resolve(Image(systemName: name))
                    img.shading = .color(c == .absent && !changed ? color.opacity(0.35) : color)
                    ctx.draw(img, at: center)
                }
            }
            .frame(width: gridWidth, height: rowHeight)
            .overlay {
                // UM alvo de clique por linha (NSView): a coluna sai da posicao. 70 botoes por linha custavam ~200 MB.
                ClickCatcher { x in
                    let pos = Int(x / cellWidth)
                    guard cols.indices.contains(pos), cells.indices.contains(cols[pos]) else { return }
                    let col = cols[pos]
                    set(i, col, ToolGrid.next(w[tools[col]] ?? ToolGrid.want(cells[col])))   // ligada -> desligada -> removida -> ligada
                }
            }
        }
        .frame(height: rowHeight)
        .overlay(alignment: .bottom) { Divider().opacity(0.3) }
    }

    /// Recebe o clique no nivel do AppKit e devolve o x local (o gesto do SwiftUI num Canvas nao recebia o clique automatico).
    private struct ClickCatcher: NSViewRepresentable {
        let onClick: (CGFloat) -> Void
        func makeNSView(context: Context) -> CatcherView { let v = CatcherView(); v.onClick = onClick; return v }
        func updateNSView(_ v: CatcherView, context: Context) { v.onClick = onClick }
        final class CatcherView: NSView {
            var onClick: ((CGFloat) -> Void)?
            override func mouseDown(with e: NSEvent) { onClick?(convert(e.locationInWindow, from: nil).x) }
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }
    }

    private func look(_ c: ToolGrid.Cell) -> (String, Color) {
        switch c {
        case .active: ("checkmark.circle.fill", skin.ok)
        case .misplaced: ("exclamationmark.triangle.fill", skin.bad)
        case .configOff: ("power", skin.warn)
        case .absent: ("circle", skin.muted)
        }
    }
}
