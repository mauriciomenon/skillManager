import SwiftUI
import SkillCore

/// Grade global em JANELA PROPRIA: uma linha por skill, uma coluna por ferramenta. Clicar marca o estado desejado; nada muda
/// ate "Aplicar" (config Claude/Codex com backup; atalhos viram UMA proposta com aprovacao e "Desfazer ultimo" na janela principal).
///
/// Desempenho (660 skills x 70 ferramentas = ~46 mil celulas): cada LINHA e um unico `Canvas` (nao 70 botoes com dica e moldura),
/// o estado atual das celulas e calculado UMA vez ao abrir, e o clique vira coluna pela posicao. So as linhas visiveis existem.
struct GridWindow: View {
    let model: Model
    /// Linhas pedidas ao abrir (lista, filtro ou selecao). As linhas mostradas (`items`) sao ESTAS chaves relidas de `model.items`
    /// a cada mudanca da lista (P-15): sem isso a grade planejava sobre o estado da abertura.
    let opened: [CatalogItem]
    @State private var items: [CatalogItem] = []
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
    /// Nome legivel e CURTO da coluna (cabe inclinado): "codex-home" -> "Codex (~/.codex)", "codex-home:system" -> "Codex · embutidas".
    static let names = Dictionary(Harnesses.everything.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    static func label(_ id: String) -> String {
        if id.hasSuffix(":system") {   // root `<tool>:system` do Scanner
            let base = label(String(id.dropLast(7)))
            return (base.components(separatedBy: " (").first ?? base) + " · embutidas"
        }
        return names[id] ?? id
    }
    @State private var folders: [String: String] = [:]
    @State private var hover = HoverColumn()   // so a legenda le: o mouse no cabecalho nao reavalia a grade inteira (P-17)
    @State private var showHelp = false
    private var help: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Grade skills × ferramentas").font(.headline)
            Text("• Cada coluna é uma pasta de onde uma ferramenta lê skills. Uma ferramenta pode ter mais de uma (o Codex lê ~/.agents/skills, ~/.codex/skills e as embutidas dele).")
            (Text("• ") + Text("Nome em azul").foregroundColor(skin.accent).bold()
             + Text(": lê a pasta global ~/.agents/skills direto e vê tudo que está lá. Só dá para desligar na config dela; remover tiraria de todas. Nome em preto: pasta própria da ferramenta."))
            Text("• Clique na bolinha avança: ligada → desligada na config (com backup) → removida → ligada. Removido vai para o lixo do app (Application Support/SkillManager/trash) e volta com “Desfazer último”.")
            Text("• Nada muda até “Aplicar”.")
            Text("• Clique no nome seleciona (⌘ alterna, ⇧ intervalo); clique direito: ações na linha ou coluna. Passe o mouse no nome da ferramenta para ver a pasta dela.")
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true).frame(width: 460).padding(16)
    }
    /// Pasta da coluna; `<tool>:system` e a `.system` dentro da pasta da ferramenta.
    private func folder(_ t: String) -> String {
        if t.hasSuffix(":system") { return (folders[String(t.dropLast(7))] ?? "?") + "/.system" }
        return folders[t] ?? "?"
    }
    /// O que a coluna e e o que cada acao faz nela (linha de detalhe sob a legenda).
    private func about(_ t: String) -> String {
        let name = Self.label(t), base = t.components(separatedBy: ":").first ?? t
        let also = tools.filter { $0 != t && ($0 == base || $0.hasPrefix(base + "-") || $0.hasPrefix(base + ":") || base.hasPrefix($0 + "-")) }
        let siblings = also.isEmpty ? "" : " Esta ferramenta também lê: " + also.map { "\(Self.label($0)) (\(folder($0)))" }.joined(separator: "; ") + "."
        if t.hasSuffix(":system") {
            return "\(name) — \(folder(t)): skills que já vêm com a ferramenta. O app não liga nem remove nada aqui; só dá para desligar na config dela.\(siblings)"
        }
        if direct.contains(t) {
            return "\(name) — lê a pasta global \(folder(t)) direto: toda skill instalada lá ela vê. Ligar: já está. Desligar: na config dela. Remover: não dá aqui (tiraria de todas as ferramentas).\(siblings)"
        }
        return "\(name) — pasta própria \(folder(t)). Ligar: cria um atalho para a skill da pasta global. Desligar: na config dela (quando o app sabe editar). Remover: tira o atalho; cópia ou pasta própria vai para o lixo do app.\(siblings)"
    }
    /// Nome inclinado a -60 graus avanca para a DIREITA da propria coluna (ate headerHeight/tan 60): sem esta folga o Canvas cortava
    /// os nomes das ultimas colunas.
    private var labelOverhang: CGFloat { headerHeight / tan(.pi / 3) + 8 }
    private var contentWidth: CGFloat { nameWidth + gridWidth + labelOverhang }

    // MARK: selecao para operacoes em lote (clique = so esta; ⌘ = alterna; ⇧ = intervalo desde a ultima)
    @State private var selRows: Set<String> = []
    @State private var selCols: Set<Int> = []
    @State private var anchorRow: String?
    @State private var anchorCol: Int?
    private func pick<T: Hashable>(_ v: T, in order: [T], sel: inout Set<T>, anchor: inout T?) {
        let m = NSEvent.modifierFlags
        if m.contains(.shift), let a = anchor, let ia = order.firstIndex(of: a), let ib = order.firstIndex(of: v) {
            sel.formUnion(order[min(ia, ib)...max(ia, ib)])
        } else if m.contains(.command) {
            if sel.contains(v) { sel.remove(v) } else { sel.insert(v) }
            anchor = v
        } else {
            sel = [v]   // como no Finder: clicar de novo no selecionado mantem (desmarcar = ⌘ ou "Limpar selecao")
            anchor = v
        }
    }
    /// Linhas alvo de uma acao: a selecao (se a linha clicada faz parte dela) ou so a linha; sem linha clicada = selecao ou mostradas.
    private func targetRows(_ i: CatalogItem? = nil) -> [CatalogItem] {
        if let i, !selRows.contains(i.key) { return [i] }
        return selRows.isEmpty ? rows : rows.filter { selRows.contains($0.key) }
    }
    private func targetCols(_ c: Int? = nil) -> [Int] {
        if let c, !selCols.contains(c) { return [c] }
        return selCols.isEmpty ? cols : cols.filter { selCols.contains($0) }
    }
    private func apply(_ w: ToolGrid.Want?, rows rs: [CatalogItem], cols cs: [Int]) {
        for i in rs { for c in cs { if let w { set(i, c, w) } else { wanted[i.key]?[tools[c]] = nil } } }
        for i in rs where wanted[i.key]?.isEmpty == true { wanted[i.key] = nil }
    }
    /// Barra de lote: aparece com qualquer selecao; vale para linhas x colunas selecionadas (sem colunas = todas mostradas).
    @ViewBuilder private var selectionBar: some View {
        if !selRows.isEmpty || !selCols.isEmpty {
            let rs = targetRows(), cs = targetCols()
            HStack(spacing: 8) {
                Text("Seleção: \(rs.count) skill(s) × \(cs.count) ferramenta(s)").font(.callout.weight(.medium))
                Button("Ligar") { apply(.on, rows: rs, cols: cs) }
                Button("Desligar na config") { apply(.off, rows: rs, cols: cs) }
                Button("Remover") { apply(.removed, rows: rs, cols: cs) }
                Button("Voltar ao atual") { apply(nil, rows: rs, cols: cs) }
                Button("Limpar seleção") { selRows = []; selCols = [] }
                Spacer()
                Text("Só marca; nada muda até “Aplicar”.").font(.caption).foregroundStyle(skin.muted)
            }.controlSize(.small)
        }
    }

    private func set(_ i: CatalogItem, _ col: Int, _ w: ToolGrid.Want) {
        guard let c = now[i.key]?[col] else { return }
        let t = tools[col]
        if w == ToolGrid.want(c) { wanted[i.key]?[t] = nil; if wanted[i.key]?.isEmpty == true { wanted[i.key] = nil } }
        else { wanted[i.key, default: [:]][t] = w }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                TextField("Filtrar skills", text: $search).textFieldStyle(.roundedBorder).frame(width: 240)
                legend("checkmark.circle.fill", skin.ok, "ligada")
                legend("power", skin.warn, "desligada na config")
                legend("exclamationmark.triangle.fill", skin.bad, "fora da restrição")
                legend("circle", skin.muted, "não vê")
                legend("checkmark.circle", skin.accent, "ligar")
                legend("power.circle", skin.accent, "desligar")
                legend("trash.circle", skin.accent, "remover")
                (Text("Nome").foregroundColor(skin.accent).bold() + Text(" = lê a pasta global")).font(.caption)
                Spacer()
                Text("\(rows.count) skills · \(tools.count) ferramentas").font(.caption).foregroundStyle(skin.muted)
                Button { showHelp.toggle() } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.borderless).help("Ajuda da grade")
                    .popover(isPresented: $showHelp, arrowEdge: .bottom) { help }
            }.controlSize(.small)
            HoverCaption(hover: hover, fallback: selCols.first, about: { about(tools[$0]) })
            selectionBar
            grid
            footer
        }
        .padding(16)
        .frame(minWidth: 900, minHeight: 500)
        .onAppear(perform: prepare)
        .task { direct = await model.directTools(); folders = await model.toolFolders(); plan = ToolGrid.plan(items, wanted: wanted, direct: direct) }
        .onChange(of: wanted) { _, w in plan = ToolGrid.plan(items, wanted: w, direct: direct) }   // so quando muda, nao a cada desenho
        .onChange(of: model.itemsGeneration) { _, _ in refresh() }
    }

    private func prepare() {
        onlyFavorites = favoritesByDefault && !favorites.isEmpty
        refresh()
    }

    /// Rele as linhas da lista atual do app. Marcacao em skill que sumiu, ou que ja chegou ao estado marcado, sai (nao fica uma
    /// "proposta fantasma" na tela); as outras ficam e o plano e refeito sobre o estado novo.
    private func refresh() {
        let fresh = Dictionary(model.items.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // primeira abertura com a lista ainda vazia (janela restaurada antes do scan): mostra o que foi pedido
        items = model.items.isEmpty ? opened : opened.compactMap { fresh[$0.key] }
        // TODAS as ferramentas do catalogo (nao so as das skills abertas): senao nao da para ligar uma skill numa ferramenta nova
        let newTools = Array(Set(items.flatMap(\.harnesses)).union(model.tools)).sorted()
        if newTools != tools { selCols = []; anchorCol = nil; hover.col = nil; tools = newTools }   // selecao de coluna e por indice
        var m: [String: [ToolGrid.Cell]] = [:]
        for i in items { m[i.key] = tools.map { ToolGrid.cell(i, $0) } }
        now = m
        let byKey = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var w = wanted
        for (k, marks) in w {
            guard let i = byKey[k] else { w[k] = nil; continue }
            let left = marks.filter { $0.value != ToolGrid.want(ToolGrid.cell(i, $0.key)) }
            w[k] = left.isEmpty ? nil : left
        }
        selRows.formIntersection(byKey.keys)
        if w != wanted { wanted = w } else { plan = ToolGrid.plan(items, wanted: w, direct: direct) }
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
            // UM NSView para o cabecalho todo: a coluna sai do ponto clicado DESCONTANDO a inclinacao do nome (o nome inclinado fica
            // por cima da coluna vizinha: com um alvo retangular por coluna, clicar no nome selecionava a coluna ao lado)
            // contentShape: sem ele o SwiftUI nao entrega clique a uma area Color.clear (nem ao NSView por cima dela)
            Color.clear.frame(width: gridWidth + labelOverhang, height: headerHeight).contentShape(Rectangle())
                .overlay {
                    HeaderCatcher(column: headerColumn, onClick: { pos in pick(cols[pos], in: cols, sel: &selCols, anchor: &anchorCol) },
                                  menu: headerMenu, onHover: { pos in let c = pos.map { cols[$0] }; if c != hover.col { hover.col = c } })
                }   // sem .help aqui: a camada de dica do SwiftUI ficava com o clique (dica vai no proprio NSView)
        }
        .frame(width: contentWidth, alignment: .leading)   // o Canvas do fundo ganha a folga dos nomes inclinados
        .background {
            Canvas { ctx, size in
                for (pos, col) in cols.enumerated() {
                    let t = tools[col]
                    if selCols.contains(col) {
                        ctx.fill(Path(CGRect(x: nameWidth + CGFloat(pos) * cellWidth, y: 0, width: cellWidth, height: size.height)), with: .color(skin.accent.opacity(0.12)))
                    }
                    var c = ctx
                    c.translateBy(x: nameWidth + CGFloat(pos) * cellWidth + cellWidth / 2, y: size.height - 6)
                    c.rotate(by: .degrees(-60))
                    c.draw(Text(Self.label(t)).font(selCols.contains(col) ? .caption2.weight(.bold) : .caption2)
                        .foregroundStyle(selCols.contains(col) || direct.contains(t) ? skin.accent : skin.fg), at: .zero, anchor: .leading)
                }
            }
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private func row(_ i: CatalogItem) -> some View {
        let cells = now[i.key] ?? [], w = wanted[i.key] ?? [:]
        return HStack(spacing: 0) {
            // Botao sem moldura (nao onTapGesture): recebe clique real, sintetico e de acessibilidade; ⌘/⇧ lidos em `pick`
            Button { pick(i.key, in: rows.map(\.key), sel: &selRows, anchor: &anchorRow) } label: {
                HStack(spacing: 4) {
                    if i.isProtected { Image(systemName: "lock.shield").font(.caption2).foregroundStyle(skin.muted) }
                    Text(i.name).font(.callout).lineLimit(1).truncationMode(.middle)
                }
                .padding(.leading, 8).frame(width: nameWidth, height: rowHeight, alignment: .leading)
                .background(selRows.contains(i.key) ? skin.accent.opacity(0.15) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                let rs = targetRows(i), cs = targetCols()
                let what = rs.count == 1 ? "“\(i.name)”" : "\(rs.count) skills"
                let whereTo = cs.count == cols.count ? "todas as ferramentas mostradas" : "\(cs.count) ferramenta(s) selecionada(s)"
                Button("Ligar \(what) em \(whereTo) (onde dá)") { apply(.on, rows: rs, cols: cs) }
                Button("Desligar \(what) na config de \(whereTo)") { apply(.off, rows: rs, cols: cs) }
                Button("Remover \(what) de \(whereTo)") { apply(.removed, rows: rs, cols: cs) }
                Button("Voltar \(what) ao estado atual") { apply(nil, rows: rs, cols: cs) }
            }
            Canvas { ctx, _ in
                for (pos, col) in cols.enumerated() where cells.indices.contains(col) {
                    let c = cells[col]
                    let mark = w[tools[col]], changed = mark.map { $0 != ToolGrid.want(c) } ?? false
                    let (name, color) = changed ? (mark == .on ? "checkmark.circle" : mark == .off ? "power.circle" : "trash.circle", skin.accent) : look(c)
                    if selCols.contains(col) {   // faixa da coluna selecionada
                        ctx.fill(Path(CGRect(x: CGFloat(pos) * cellWidth, y: 0, width: cellWidth, height: rowHeight)), with: .color(skin.accent.opacity(0.10)))
                    }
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

    /// Posicao (em `cols`) da coluna sob o ponto do cabecalho (origem no canto superior esquerdo da area das colunas). O nome da coluna
    /// sai do centro dela, embaixo, subindo a 60 graus para a direita: volta pela inclinacao ate a linha de base.
    private func headerColumn(_ p: CGPoint) -> Int? {
        let base = headerHeight - 6
        let x = p.y < base ? p.x - (base - p.y) / tan(.pi / 3) : p.x
        let pos = Int(floor(x / cellWidth))
        return cols.indices.contains(pos) ? pos : nil
    }
    private func headerMenu(_ pos: Int) -> [(String, () -> Void)] {
        let col = cols[pos], cs = targetCols(col), rs = targetRows()
        let what = cs.count == 1 ? tools[col] : "\(cs.count) ferramentas"
        return [("Ligar em \(what) nas \(rs.count) skills", { apply(.on, rows: rs, cols: cs) }),
                ("Desligar na config de \(what) nas \(rs.count) skills", { apply(.off, rows: rs, cols: cs) }),
                ("Remover de \(what) nas \(rs.count) skills", { apply(.removed, rows: rs, cols: cs) }),
                ("Voltar ao estado atual", { apply(nil, rows: rs, cols: cs) })]
    }

    /// Cabecalho: clique esquerdo seleciona a coluna sob o ponto; clique direito abre o menu de lote dela (NSMenu).
    private struct HeaderCatcher: NSViewRepresentable {
        let column: (CGPoint) -> Int?
        let onClick: (Int) -> Void
        let menu: (Int) -> [(String, () -> Void)]
        let onHover: (Int?) -> Void
        func makeNSView(context: Context) -> V { let v = V(); update(v); return v }
        func updateNSView(_ v: V, context: Context) { update(v) }
        private func update(_ v: V) { v.column = column; v.onClick = onClick; v.items = menu; v.onHover = onHover }
        final class V: NSView {
            var column: ((CGPoint) -> Int?)?, onClick: ((Int) -> Void)?, items: ((Int) -> [(String, () -> Void)])?, onHover: ((Int?) -> Void)?
            private var actions: [() -> Void] = []
            override var isFlipped: Bool { true }
            // passar o mouse no nome mostra a pasta da coluna na linha de detalhe (a dica nativa nao muda por coluna)
            override func updateTrackingAreas() {
                super.updateTrackingAreas()
                trackingAreas.forEach(removeTrackingArea)
                addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
            }
            override func mouseMoved(with e: NSEvent) { onHover?(column?(convert(e.locationInWindow, from: nil))) }
            override func mouseExited(with e: NSEvent) { onHover?(nil) }
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
            private var lastDown: TimeInterval = -1
            override func mouseDown(with e: NSEvent) {
                // o MESMO clique pode chegar duas vezes (mesmo carimbo de tempo): com ⌘ isso marcava e desmarcava na hora
                guard e.timestamp != lastDown else { return }
                lastDown = e.timestamp
                if let pos = column?(convert(e.locationInWindow, from: nil)) { onClick?(pos) }
            }
            override func menu(for e: NSEvent) -> NSMenu? {
                guard let pos = column?(convert(e.locationInWindow, from: nil)), let list = items?(pos) else { return nil }
                let m = NSMenu()
                actions = list.map(\.1)
                for (k, (title, _)) in list.enumerated() {
                    let it = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
                    it.target = self; it.tag = k; m.addItem(it)
                }
                return m
            }
            @objc private func run(_ it: NSMenuItem) { if actions.indices.contains(it.tag) { actions[it.tag]() } }
        }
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

/// Coluna sob o mouse no cabecalho da grade. Fora do `@State` da grade: so a legenda observa, entao mover o mouse redesenha uma
/// linha de texto, nao as centenas de linhas da grade (revisao 11, P-17).
@Observable final class HoverColumn { var col: Int? }

private struct HoverCaption: View {
    let hover: HoverColumn
    let fallback: Int?
    let about: (Int) -> String
    @Environment(\.skin) private var skin

    var body: some View {
        // Altura FIXA: a linha aparecia so com o mouse num nome de ferramenta e empurrava a grade para baixo; as celulas andavam
        // sob o cursor e o clique caia na linha de cima (visto na tela em 16/10)
        let col = hover.col ?? fallback
        Text(col.map(about) ?? "Passe o mouse no nome de uma ferramenta para ver a pasta dela e o que cada ação faz ali.")
            .font(.caption).foregroundStyle(col == nil ? skin.muted : skin.fg)
            .lineLimit(2).frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30, alignment: .topLeading)
    }
}
