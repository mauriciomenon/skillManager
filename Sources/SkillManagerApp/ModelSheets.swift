import SwiftUI
import SkillCore

/// Qual interface o usuario esta usando agora (a janela que esta na frente).
enum UIKind { case classic, new }

/// TODAS as folhas e confirmacoes acionadas pelo `Model` (proposta de atalhos, ferramentas de uma skill, tirar de ferramentas,
/// restaurar, CLI...). Aplicado nas DUAS interfaces; cada folha so aparece na interface ativa (`model.activeUI`), senao a acao
/// feita na nova abriria a folha na janela classica (ou nas duas).
struct ModelSheets: ViewModifier {
    @Bindable var model: Model
    let ui: UIKind
    @Environment(\.controlActiveState) private var active

    // So a interface ATIVA escreve: quando a outra janela vem para a frente, o SwiftUI desmonta a folha desta e chama set(nil),
    // o que apagaria a acao pendente antes da janela ativa mostra-la.
    private func gate<T>(_ kp: ReferenceWritableKeyPath<Model, T?>) -> Binding<T?> {
        Binding(get: { model.activeUI == ui ? model[keyPath: kp] : nil }, set: { if model.activeUI == ui { model[keyPath: kp] = $0 } })
    }
    private func gate(_ kp: ReferenceWritableKeyPath<Model, Bool>) -> Binding<Bool> {
        Binding(get: { model.activeUI == ui && model[keyPath: kp] }, set: { if model.activeUI == ui { model[keyPath: kp] = $0 } })
    }

    func body(content: Content) -> some View {
        content
            // so a janela da frente vira a ativa (reabrir a outra nao rouba). Com folha aberta, a dona fica fixa: trazer a outra janela
            // para a frente nao faz a folha pular de janela no meio da decisao.
            .onAppear { if active == .key && !model.anySheetOpen { model.activeUI = ui } }
            .onChange(of: active) { _, s in if s == .key && !model.anySheetOpen { model.activeUI = ui } }
            // PEDIDO novo feito na janela da frente: ela vira a dona. Trocar de janela sem pedir nada nao muda. Com folha JA aberta
            // (talvez na outra janela, com texto digitado), um pedido que chega em segundo plano (ex.: cliReport) nao rouba a dona.
            .onChange(of: model.sheetKey) { old, _ in if active == .key && Model.noSheet(old) { model.activeUI = ui } }
            .sheet(item: gate(\.proposal)) { ProposalSheet(model: model, proposal: $0) }
            .sheet(item: gate(\.editingRestriction)) { RestrictionSheet(model: model, group: $0.items) }
            .sheet(item: gate(\.editingTheme)) { ThemeSheet(model: model, group: $0.items) }
            .sheet(item: gate(\.editingTools)) { g in if let i = g.items.first { ToolLinksSheet(model: model, item: i) } }
            .sheet(item: gate(\.reviewingConfigBox)) { ConfigRefsSheet(model: model, tool: $0.tool) }
            .sheet(item: gate(\.multiRemoval)) { MultiToolRemovalSheet(model: model, items: $0.items) }
            .sheet(isPresented: gate(\.editingPlugins)) { PluginsSheet(model: model) }
            .sheet(item: gate(\.restoringConfigs)) { ConfigRestoreSheet(model: model, row: $0) }
            .sheet(item: gate(\.comparing)) { g in if g.items.count == 2 { CompareSheet(a: g.items[0], b: g.items[1]) } }
            .sheet(item: gate(\.openDoc)) { g in if let i = g.items.first { SkillDocSheet(model: model, item: i) } }
            .sheet(item: gate(\.rebuilding)) { RebuildSheet(model: model, plan: $0.plan) }
            .sheet(item: gate(\.removingFromTool)) { ToolRemovalSheet(model: model, plan: $0.plan, scoped: $0.scoped) }
            .sheet(item: gate(\.cliPlan)) { CLIPlanSheet(model: model, plan: $0) }
            .sheet(item: gate(\.cliReport)) { CLIReportSheet(report: $0) }
            .sheet(isPresented: gate(\.installing)) { InstallSheet(model: model) }
            .sheet(item: gate(\.copyToLink)) { CopyToLinkSheet(model: model, plan: $0.plan) }
            .confirmationDialog("Restaurar cópias verificadas?", isPresented: Binding(get: { model.activeUI == ui && model.confirmingRestore != nil }, set: { if !$0 && model.activeUI == ui { model.confirmingRestore = nil } }),
                                titleVisibility: .visible, presenting: model.confirmingRestore) { g in
                Button("Restaurar \(g.items.count)") { model.restoreVerified(g.items) }
                Button("Cancelar", role: .cancel) { model.confirmingRestore = nil }
            } message: { g in Text("Copia, de uma pasta que bate com o hash do lock, \(g.items.count) skill(s) para a pasta global. Nunca sobrescreve.") }
            .confirmationDialog(model.restoring?.outsideDepot == true ? "Copiar para a pasta global?" : "Restaurar uma cópia que não confere com o lock?",
                                isPresented: Binding(get: { model.activeUI == ui && model.restoring != nil }, set: { if !$0 && model.activeUI == ui { model.restoring = nil } }),
                                titleVisibility: .visible, presenting: model.restoring) { c in
                Button(c.outsideDepot ? "Copiar" : "Restaurar mesmo assim", role: .destructive) { model.restore(c, confirmedUnverified: !c.verified) }
                Button("Cancelar", role: .cancel) { model.restoring = nil }
            } message: { c in
                Text(c.outsideDepot
                     ? "Copia \(c.source) para a pasta global como “\(c.name)”. A pasta em \(c.tool) continua lá: ficam duas cópias." + (c.verified ? "" : " O conteúdo não confere com o lock.")
                     : "Copia \(c.source) para a pasta global como “\(c.name)”. O conteúdo pode ser de outra versão.")
            }
            .confirmationDialog("Restaurar o lock deste backup?", isPresented: Binding(get: { model.activeUI == ui && model.confirmingLockRestore != nil }, set: { if !$0 && model.activeUI == ui { model.confirmingLockRestore = nil } }),
                                titleVisibility: .visible, presenting: model.confirmingLockRestore) { row in
                Button("Restaurar lock", role: .destructive) { model.restoreLock(from: row) }
                Button("Cancelar", role: .cancel) { model.confirmingLockRestore = nil }
            } message: { row in
                Text("O lock atual é guardado antes (dá para voltar). Origem: \(row.url.lastPathComponent)"
                     + (row.verification.hasManifest ? "" : "\n\nATENÇÃO: este backup é antigo e NÃO tem manifesto; não há prova de que esteja completo. Só restaure se você confia nele."))
            }
    }
}

extension Model {
    /// Alguma folha/confirmacao do `ModelSheets` esta aberta (fixa a janela dona enquanto durar).
    var anySheetOpen: Bool {
        proposal != nil || editingRestriction != nil || editingTheme != nil || editingTools != nil || reviewingConfig != nil
            || multiRemoval != nil || editingPlugins || restoringConfigs != nil || comparing != nil || openDoc != nil || rebuilding != nil
            || removingFromTool != nil || cliPlan != nil || cliReport != nil || installing || confirmingRestore != nil || restoring != nil
            || confirmingLockRestore != nil || copyToLink != nil
    }
    /// Identidade de cada pedido de folha: muda quando uma abre, fecha ou e substituida por outra do mesmo tipo.
    var sheetKey: String {
        func s<T: Identifiable>(_ x: T?) -> String { x.map { "\($0.id)" } ?? "-" }
        return [s(proposal), s(editingRestriction), s(editingTheme), s(editingTools), reviewingConfig ?? "-", s(multiRemoval), "\(editingPlugins)",
                s(restoringConfigs), s(comparing), s(openDoc), s(rebuilding), s(removingFromTool), s(cliPlan), s(cliReport), "\(installing)",
                s(confirmingRestore), restoring.map { "\($0.name)|\($0.source)" } ?? "-", s(confirmingLockRestore), s(copyToLink)].joined(separator: "|")
    }
    /// `sheetKey` sem nenhuma folha aberta (todo componente "-" ou "false").
    static func noSheet(_ key: String) -> Bool { key.split(separator: "|", omittingEmptySubsequences: false).allSatisfy { $0 == "-" || $0 == "false" } }
    /// `reviewingConfig` e uma String; a folha precisa de um item identificavel.
    struct ToolBox: Identifiable { var id: String { tool }; let tool: String }
    var reviewingConfigBox: ToolBox? {
        get { reviewingConfig.map(ToolBox.init) }
        set { reviewingConfig = newValue?.tool }
    }
}
