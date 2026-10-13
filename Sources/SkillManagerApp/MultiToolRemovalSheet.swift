import SwiftUI
import SkillCore

/// Tirar as skills selecionadas de UMA OU VARIAS ferramentas. O app decide por skill: atalho -> remove o atalho; copia identica ->
/// Lixeira; pasta propria -> Lixeira (so se marcar); ferramenta que le a pasta global direto -> nao da por atalho (no Claude:
/// desligar no settings.json). A pasta global e o lock do `skills` nunca mudam. Tudo numa leva: "Desfazer ultimo" volta tudo.
struct MultiToolRemovalSheet: View {
    let model: Model
    let items: [CatalogItem]
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var plans: [ToolRemovalPlan] = []
    @State private var include: Set<ToolRemovalPlan.Action> = [.removeLink, .removeBrokenLink, .trashCopy]
    @State private var claudeOff = true
    @State private var loading = false

    private var tools: [String] { Array(Set(items.flatMap(\.harnesses))).sorted() }
    /// No Claude, o que nao sai por atalho vira "desligar no settings.json".
    private var claudeCannot: Set<String> {
        guard let p = plans.first(where: { $0.tool == "claude-code" }) else { return [] }
        let dirs = Set(p.entries(.cannot).map(\.dir))
        return Set(items.filter { dirs.contains($0.dir) }.map(\.name))
    }
    private var total: Int { plans.flatMap(\.entries).filter { include.contains($0.action) }.count + (claudeOff ? claudeCannot.count : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tirar \(items.count) skill(s) de ferramentas").font(.title3.weight(.semibold))
            Text("Escolha as ferramentas. Para cada skill o app usa o jeito certo: remove o atalho, manda a cópia idêntica para a Lixeira, ou (no Claude, que lê a pasta global direto) desliga no settings.json. A pasta global, o lock do skills e as outras ferramentas não mudam.")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 16) {
                List(tools, id: \.self) { t in
                    Toggle(t, isOn: Binding(get: { chosen.contains(t) }, set: { if $0 { chosen.insert(t) } else { chosen.remove(t) } }))
                }.frame(width: 220, height: 320)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if loading { ProgressView().controlSize(.small) }
                        if chosen.isEmpty { Text("Marque ao menos uma ferramenta.").foregroundStyle(skin.muted) }
                        ForEach(plans, id: \.tool) { p in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.tool).font(.callout.weight(.semibold))
                                ForEach(ToolRemovalPlan.Action.allCases, id: \.self) { a in
                                    let n = p.entries(a).count
                                    if n > 0 {
                                        Text("\(n) · \(a == .cannot && p.tool == "claude-code" ? "lê a pasta global ou é de plugin: desligar no settings.json" : a.label)")
                                            .font(.caption).foregroundStyle(a == .cannot ? skin.warn : skin.muted)
                                    }
                                }
                                if p.entries.isEmpty { Text("nada destas skills nesta ferramenta").font(.caption).foregroundStyle(skin.muted) }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 320)
            }
            HStack(spacing: 14) {
                Toggle("Atalhos", isOn: bind(.removeLink))
                Toggle("Cópias idênticas → Lixeira", isOn: bind(.trashCopy))
                Toggle("Pastas próprias → Lixeira", isOn: bind(.trashOwnFolder))
                if !claudeCannot.isEmpty { Toggle("Desligar \(claudeCannot.count) no Claude", isOn: $claudeOff) }
            }.toggleStyle(.checkbox).controlSize(.small)
            HStack {
                Text("Uma ação só: “Desfazer último” volta os atalhos e as pastas da Lixeira de todas as ferramentas.").font(.caption).foregroundStyle(skin.muted)
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar (\(total))") {
                    model.applyMultiToolRemoval(plans, include: include, claudeOffNames: claudeOff ? claudeCannot : [])
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(total == 0 || loading)
            }
        }
        .padding(20).frame(width: 760)
        .onAppear { chosen = (model.multiRemovalPreset.isEmpty ? model.criteria.tools : model.multiRemovalPreset).intersection(tools); model.multiRemovalPreset = [] }
        .task(id: chosen) {
            loading = true
            plans = await model.multiToolPlans(items, tools: chosen.sorted())
            loading = false
        }
    }

    private func bind(_ a: ToolRemovalPlan.Action) -> Binding<Bool> {
        Binding(get: { include.contains(a) }, set: { if $0 { include.insert(a); if a == .removeLink { include.insert(.removeBrokenLink) } } else { include.remove(a); if a == .removeLink { include.remove(.removeBrokenLink) } } })
    }
}
