import SwiftUI
import AppKit
import SkillCore

/// Painel da direita quando nenhuma skill esta selecionada: os problemas da lista atual AGRUPADOS por tipo, cada um dizendo o
/// impacto, o que o app faz e o botao da acao (lote so quando e seguro; o resto abre a skill ou seleciona o grupo).
struct ProblemsPanel: View {
    let model: Model
    /// De onde vem a lista: nil = a lista atual da interface classica (filtros dela); a interface nova passa TODAS as skills.
    var source: [CatalogItem]? = nil
    /// Interface que mostra o painel: os botoes de selecionar/abrir agem NELA (a nova nao pode mexer na selecao da classica).
    var ui: UIKind = .classic
    @Environment(\.skin) private var skin
    private func pickLabel(_ n: Int, _ noun: String) -> String { ui == .classic ? "Selecionar as \(n)\(noun)" : "As \(n)\(noun) na grade…" }
    @State private var confirmingNames: [CatalogItem]?

    var body: some View {
        let list = source ?? model.visible
        let groups = IssueGuide.groups(list)
        // vazio so quando NAO ha avisos, orcamento estourado nem copias divergentes (antes os dois cartoes sumiam)
        if groups.isEmpty && Budget.overLimit(model.items, limits: model.budgetLimits).isEmpty && IssueGuide.sameNameDifferentContent(model.items).isEmpty {
            ContentUnavailableView("Selecione uma skill", systemImage: "sidebar.right", description: Text("Nenhum problema nas skills da lista. Origem, onde aparece e avisos ficam aqui."))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Problemas por tipo").font(.title3.weight(.semibold))
                    Text("Das \(list.count) skills da lista, \(groups.reduce(0) { $0 + $1.items.count }) têm problema (conta o mais grave de cada uma). Selecione uma skill para ver todos os avisos dela.")
                        .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                    budgetCard
                    conflictsCard
                    ForEach(groups, id: \.code) { g in card(g.code, g.items) }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            .confirmationDialog("Usar o nome da pasta como name?", isPresented: Binding(get: { confirmingNames != nil }, set: { if !$0 { confirmingNames = nil } }),
                                titleVisibility: .visible, presenting: confirmingNames) { its in
                Button("Gravar em \(its.count) skill(s)") { model.fixNamesFromFolders(its); confirmingNames = nil }
                Button("Cancelar", role: .cancel) { confirmingNames = nil }
            } message: { its in
                Text("O campo name do SKILL.md de \(its.count) skill(s) vira o nome da pasta (ex.: \(its.prefix(3).map(\.dir).joined(separator: ", "))). Backup antes de cada arquivo.")
            }
        }
    }

    /// Ferramentas acima do limite de contexto que o usuario definiu (pagina da ferramenta). Some quando nao ha nenhuma.
    @ViewBuilder private var budgetCard: some View {
        let over = Budget.overLimit(model.items, limits: model.budgetLimits)
        if !over.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Label("Acima do orçamento de contexto · \(over.count)", systemImage: "gauge.with.dots.needle.100percent").font(.callout.weight(.semibold)).foregroundStyle(skin.bad)
                Text("Nome + descrição de cada skill que a ferramenta carrega entram em TODA sessão. O app não desliga nada sozinho: abra a ferramenta e desligue ou tire as mais pesadas (ou suba o limite).")
                    .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(over, id: \.tool) { o in
                    HStack {
                        Text("\(o.tool): ~\(o.total) de \(o.limit) tokens").font(.caption.monospacedDigit())
                        Button(ui == .classic ? "Abrir \(o.tool)" : "\(o.tool) na grade…") { model.showTool(o.tool, ui: ui) }.controlSize(.small)
                    }
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Mesmo nome, conteudo diferente: cada ferramenta pode estar usando uma versao. So mostra; o app nao escolhe qual vale.
    @ViewBuilder private var conflictsCard: some View {
        let c = IssueGuide.sameNameDifferentContent(model.items)
        if !c.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Label("Mesmo nome, conteúdo diferente · \(c.count)", systemImage: "square.on.square.dashed").font(.callout.weight(.semibold)).foregroundStyle(skin.warn)
                Text("A “mesma” skill existe em versões diferentes em pastas diferentes: cada ferramenta pode estar usando uma. O app não escolhe qual vale: selecione, compare no painel (Onde aparece) e tire a cópia velha da ferramenta.")
                    .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                Text(c.prefix(8).map { "\($0.name) (\($0.items.count))" }.joined(separator: ", ") + (c.count > 8 ? "…" : "")).font(.caption.monospaced())
                Button(pickLabel(c.reduce(0) { $0 + $1.items.count }, " cópias")) { model.show(c.flatMap(\.items), ui: ui) }.controlSize(.small)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func card(_ code: String, _ items: [CatalogItem]) -> some View {
        let g = IssueGuide.guide(code), bad = items.first?.health == .bad
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: bad ? "xmark.octagon.fill" : "exclamationmark.triangle.fill").foregroundStyle(bad ? skin.bad : skin.warn)
                Text("\(g.title) · \(items.count)").font(.callout.weight(.semibold))
            }
            Text(g.impact).font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            Text("O que o app faz: \(IssueGuide.appDoes(code))").font(.caption).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(pickLabel(items.count, "")) { model.show(items, ui: ui) }
                action(code, items)
            }.controlSize(.small)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func action(_ code: String, _ items: [CatalogItem]) -> some View {
        switch IssueGuide.appFix(code) {
        case .useFolderName:
            let ok = items.filter(IssueGuide.folderNameFixable)
            Button("Usar o nome da pasta (\(ok.count))") { confirmingNames = ok }.disabled(ok.isEmpty)
                .help(ok.count < items.count ? "\(items.count - ok.count) ficam de fora: de plugin ou com pasta fora do padrão (abra uma a uma)." : "")
        case .editDescription:
            Button("Abrir a primeira para editar") { if let f = items.first { model.openDoc = Model.ItemGroup(items: [f]) } }
        case .links:
            let fixable = model.suggestions.filter { [.repairLinks, .removeDeadLinks].contains($0.kind) }
            ForEach(fixable, id: \.id) { s in Button(s.kind == .repairLinks ? "Reapontar (\(s.items.count))…" : "Remover órfãos (\(s.items.count))…") { model.propose(s.kind, items: s.items) } }
        case .manual:
            if code == "YAML_INVALID" || code == "SKILL_MD_UNREADABLE", let f = items.first {
                Button("Abrir o primeiro SKILL.md") { SafeOpen.skillMarkdown(URL(fileURLWithPath: f.key).appendingPathComponent("SKILL.md")) }
            } else if code != "CONTAINER", let f = items.first {
                Button("Mostrar a primeira no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.key)]) }
            }
        }
    }
}

extension Model {
    /// "Nome diferente da pasta" em lote: so as que `IssueGuide.folderNameFixable` aceita. Uma skill por vez (todas as copias, backup
    /// antes); a primeira falha para tudo e diz quantas foram. Um rescan no fim.
    func fixNamesFromFolders(_ targets: [CatalogItem]) {
        let pick = targets.filter(IssueGuide.folderNameFixable)
        guard !pick.isEmpty else { return }
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        let jobs = pick.map { (name: $0.name, dirs: $0.keys, value: $0.dir) }
        Task {
            var done = 0
            do {
                for j in jobs {
                    try await Task.detached { _ = try SkillDoc.save(dirs: j.dirs, key: "name", value: j.value, backup: backup) }.value
                    done += 1
                }
                note("name = nome da pasta em \(done) skill(s) (backup feito antes)")
            } catch { note("parou em \(done) de \(jobs.count): \(error)") }
            await logSafely("info", "name <- pasta: \(done) de \(jobs.count) (\(jobs.prefix(done).map(\.name).joined(separator: ", ")))")
            await rescan()
        }
    }
}
