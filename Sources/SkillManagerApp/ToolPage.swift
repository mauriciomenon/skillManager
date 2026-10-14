import SwiftUI
import SkillCore

/// Cabecalho da pagina de UMA ferramenta (quando se clica nela na lateral): quem a gerencia, como as skills dela estao instaladas e o que
/// da para fazer. Antes, clicar numa ferramenta so filtrava a lista.
struct ToolHeader: View {
    @Bindable var model: Model
    let tool: String
    @Environment(\.skin) private var skin

    private var info: ToolInfo? { model.toolInfos[tool] }
    private var plan: ToolRemovalPlan? { model.toolPlans[tool] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(info?.name ?? tool).font(.title3.weight(.semibold))
                Text(tool).font(.caption.monospaced()).foregroundStyle(skin.muted)
                Spacer()
            }
            if let i = info {
                Label {
                    Text(i.found == nil ? i.manager : "Gerenciada por: \(i.manager)").font(.callout)
                    + Text(i.found.map { "  ·  \($0.path)" } ?? "").font(.caption).foregroundColor(skin.muted)
                } icon: { Image(systemName: i.found == nil ? "questionmark.circle" : "shippingbox") }.labelStyle(.titleAndIcon)
            } else { Text("Detectando como está instalada…").font(.caption).foregroundStyle(skin.muted) }

            if let p = plan, !p.entries.isEmpty {
                let direct = p.entries(.cannot).count
                if direct == p.entries.count {
                    Text("Esta ferramenta lê a pasta global (~/.agents/skills) direto: as \(direct) skills dela são as mesmas de todas as outras ferramentas que fazem o mesmo. Não existe atalho dela para tirar; para sumir daqui é preciso desinstalar a skill (npx skills) ou restringi-la a outras ferramentas.")
                        .font(.caption).foregroundStyle(skin.muted).lineLimit(3).help("Esta ferramenta lê a pasta global direto")
                } else {
                    HStack(spacing: 12) {
                        stat("\(p.entries(.removeLink).count)", "atalhos")
                        stat("\(p.entries(.trashCopy).count)", "cópias")
                        stat("\(p.entries(.trashOwnFolder).count)", "pastas próprias")
                        stat("\(p.entries(.removeBrokenLink).count)", "atalhos quebrados")
                        if direct > 0 { stat("\(direct)", "leem a pasta global") }
                        Spacer()
                        Button("Tirar skills desta ferramenta…") { model.openToolRemoval(tool: tool, onlySelected: false) }
                        if !model.selection.isEmpty {
                            Button("Só as \(model.selection.count) selecionadas…") { model.openToolRemoval(tool: tool, onlySelected: true) }
                        }
                    }
                }
            }
            budgetRow
            configRow
            if let fam = Model.configFamily(tool) {
                let name = Model.configName(fam)
                let sel = model.seenBy(model.selectedItems, fam)
                HStack(spacing: 10) {
                    Image(systemName: "poweroff").foregroundStyle(skin.muted)
                    Text("Desligadas só no \(name): \(model.items.filter { model.isConfigOff($0, fam) }.count)").font(.callout)
                    if !sel.isEmpty {
                        Button("Desligar as \(sel.filter { !model.isConfigOff($0, fam) }.count) selecionadas no \(name)") { model.setConfigOff(sel, family: fam, off: true) }.controlSize(.small)
                        Button("Religar (\(sel.filter { model.isConfigOff($0, fam) }.count))") { model.setConfigOff(sel, family: fam, off: false) }.controlSize(.small)
                    }
                    Spacer()
                }.help("Usa o skillOverrides do próprio Claude Code: a skill some só do Claude, sem apagar nada e sem afetar as outras ferramentas nem o lock do skills")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)   // sem isto o texto longo pedia a largura de uma linha so e empurrava a tela para fora
        .padding(.horizontal, 14).padding(.vertical, 10).background(skin.panel).overlay(alignment: .bottom) { Divider() }
        .task(id: tool) { await model.loadToolPlan(tool) }
    }

    /// Orcamento de contexto: nome + descricao de TODA skill que a ferramenta ve entram em toda sessao. Mostra o total e as mais pesadas.
    @ViewBuilder private var budgetRow: some View {
        let mine = model.items.filter { $0.activeHarnesses.contains(tool) && !$0.broken }   // desligada na config nao pesa
        let total = Budget.total(model.items, tool: tool)
        let limit = model.budgetLimits[tool] ?? 0, over = limit > 0 && total > limit
        if total > 0 {
            let heavy = mine.sorted { $0.contextTokens > $1.contextTokens }.prefix(3)
            HStack(spacing: 10) {
                Image(systemName: over ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.33percent").foregroundStyle(over ? skin.bad : skin.muted)
                Text("Peso no contexto: ~\(total) tokens em toda sessão (\(mine.count) skills)" + (over ? " — \(total - limit) acima do limite" : "")).font(.callout)
                    .foregroundStyle(over ? skin.bad : skin.fg)
                TextField("limite", value: Binding(get: { limit > 0 ? limit : nil }, set: { model.setBudgetLimit(tool, $0 ?? 0) }), format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 80).controlSize(.small)
                    .help("Limite de tokens desta ferramenta (vazio = sem limite). Acima dele o app avisa aqui e em “Problemas por tipo”.")
                Text("mais pesadas: " + heavy.map { "\($0.name) ~\($0.contextTokens)" }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.tail)
                Spacer()
            }.help("Estimativa: ~4 caracteres por token, só nome + descrição (o corpo só entra quando a skill é usada)")
        }
    }

    /// Entradas por skill na config desta ferramenta (so Codex e Claude Code tem formato conhecido).
    @ViewBuilder private var configRow: some View {
        let refs = model.configRefs.filter { $0.tool == tool }
        if let fam = Model.configFamily(tool), let e = model.jsonConfigErrors[fam] ?? (["claude-code", "codex"].contains(fam) ? model.configRefsError : nil) {
            Label("Config ilegível: \(e)", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(skin.bad)
        } else if !refs.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "doc.badge.gearshape").foregroundStyle(skin.muted)
                Text("Config da ferramenta: \(refs.count) entrada(s) de skills, \(refs.filter(\.orphan).count) sem skill no disco").font(.callout)
                Button("Revisar entradas…") { model.reviewingConfig = tool }.controlSize(.small)
                Spacer()
            }
        }
    }

    private func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(n).font(.headline.monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(skin.muted)
        }
    }
}

/// Diff do que sera feito com as skills de uma ferramenta, por TIPO de instalacao. Cada grupo liga/desliga; o que o app nao pode fazer so e
/// informado. A pasta global e o registro do npx skills nunca mudam.
struct ToolRemovalSheet: View {
    let model: Model
    let plan: ToolRemovalPlan
    let scoped: Bool
    @State private var include: Set<ToolRemovalPlan.Action> = [.removeLink, .removeBrokenLink, .trashCopy]
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    private var total: Int { plan.entries.filter { include.contains($0.action) }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tirar skills de \(plan.tool)").font(.title3.weight(.semibold))
            Text(scoped ? "Só as skills que estão selecionadas na lista." : "Todas as skills desta ferramenta.").font(.caption).foregroundStyle(skin.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ToolRemovalPlan.Action.allCases, id: \.self) { a in
                        let es = plan.entries(a)
                        if !es.isEmpty { group(a, es) }
                    }
                }
            }.frame(height: 340)
            Text("A pasta global (~/.agents/skills) e o registro do npx skills não mudam: a skill continua instalada para as outras ferramentas. Cópias e pastas vão para o lixo do app (Application Support/SkillManager/trash, com diário) e dá para desfazer.")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar (\(total))") { model.applyToolRemoval(plan, include: include); dismiss() }.keyboardShortcut(.defaultAction).disabled(total == 0)
            }
        }
        .padding(20).frame(width: 640).modifier(Themed(skin: skin))
    }

    @ViewBuilder private func group(_ a: ToolRemovalPlan.Action, _ es: [ToolRemovalPlan.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if a.applicable {
                Toggle(isOn: Binding(get: { include.contains(a) }, set: { if $0 { include.insert(a) } else { include.remove(a) } })) {
                    Text("\(es.count) · \(a.label)").font(.callout.weight(.semibold)).foregroundStyle(a == .trashOwnFolder ? skin.warn : skin.fg)
                }
            } else {
                Text("\(es.count) · \(a.label)").font(.callout.weight(.semibold)).foregroundStyle(skin.muted)
            }
            if a == .trashOwnFolder { Text("Conteúdo que só existe nesta ferramenta. Fica desmarcado por padrão.").font(.caption).foregroundStyle(skin.warn) }
            ForEach(es.prefix(8)) { e in
                VStack(alignment: .leading, spacing: 0) {
                    Text(e.dir).font(.caption.weight(.medium))
                    Text("\(e.path) — \(e.detail)").font(.caption2.monospaced()).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.middle)
                }.padding(.leading, 18)
            }
            if es.count > 8 { Text("… e mais \(es.count - 8)").font(.caption).foregroundStyle(skin.muted).padding(.leading, 18) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}
