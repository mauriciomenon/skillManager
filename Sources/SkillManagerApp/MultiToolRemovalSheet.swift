import SwiftUI
import SkillCore

/// Tirar as skills selecionadas de UMA OU VARIAS ferramentas. O app decide por skill: atalho -> remove o atalho; copia identica ->
/// Lixeira; pasta propria -> Lixeira (so se marcar); ferramenta que le a pasta global direto -> nao da por atalho (com config
/// editavel: desligar nela). A pasta global e o lock do `skills` nunca mudam. Tudo numa leva: "Desfazer ultimo" volta tudo.
struct MultiToolRemovalSheet: View {
    let model: Model
    let items: [CatalogItem]
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var plans: [ToolRemovalPlan] = []
    @State private var include: Set<ToolRemovalPlan.Action> = [.removeLink, .removeBrokenLink, .trashCopy]
    @State private var skipOff: Set<String> = []   // familias de config em que o usuario NAO quer desligar
    @State private var loading = false

    private var tools: [String] { Array(Set(items.flatMap(\.harnesses))).sorted() }
    /// Toda ferramenta com config editavel (Claude, Codex, as JSON): o que nao sai por atalho (le a pasta global direto, ou e de
    /// plugin) vira "desligar na config". Protegida nunca entra; ja desligada tambem nao (nada a fazer). Familia -> chaves.
    private var cannot: [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for fam in Model.configFamilies {
            let dirs = Set(plans.filter { Model.configFamily($0.tool) == fam }.flatMap { $0.entries(.cannot) }.map(\.dir))
            let keys = Set(items.filter { dirs.contains($0.dir) && !$0.isProtected && !model.isConfigOff($0, fam) && (fam != "codex" || !$0.broken) }.map(\.key))
            if !keys.isEmpty { out[fam] = keys }
        }
        return out
    }
    private var configOff: [String: Set<String>] { cannot.filter { !skipOff.contains($0.key) } }
    private var total: Int { plans.flatMap(\.entries).filter { include.contains($0.action) }.count + configOff.values.reduce(0) { $0 + $1.count } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tirar \(items.count) skill(s) de ferramentas").font(.title3.weight(.semibold))
            Text("Escolha as ferramentas. Para cada skill o app usa o jeito certo: remove o atalho, manda a cópia idêntica para o lixo do app (com diário), ou (na ferramenta que lê a pasta global direto) desliga na config dela. A pasta global, o lock do skills e as outras ferramentas não mudam.")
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
                                        Text("\(n) · \(a == .cannot ? Model.configFamily(p.tool).map { "lê a pasta global\($0 == "claude-code" ? ", é de plugin" : "") ou é protegida: desligar no \(Model.configFile($0)) (protegidas ficam)" } ?? a.label : a.label)")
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
                Toggle("Cópias idênticas → lixo do app", isOn: bind(.trashCopy))
                Toggle("Pastas próprias → lixo do app", isOn: bind(.trashOwnFolder))
                ForEach(Model.configFamilies.filter { cannot[$0] != nil }, id: \.self) { fam in
                    Toggle("Desligar \(cannot[fam]?.count ?? 0) no \(Model.configName(fam))",
                           isOn: Binding(get: { !skipOff.contains(fam) }, set: { if $0 { skipOff.remove(fam) } else { skipOff.insert(fam) } }))
                }
            }.toggleStyle(.checkbox).controlSize(.small)
            HStack {
                Text("Uma ação só: “Desfazer último” volta os atalhos, as pastas do lixo do app e religa o que esta ação desligou nas configs .")
                    .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar (\(total))") {
                    model.applyMultiToolRemoval(plans, include: include, configOff: configOff)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(total == 0 || loading)
            }
        }
        .padding(20).frame(width: 760)
        // filtro de ferramentas da CLASSICA so pre-marca quando a folha vem dela (da interface nova vinha marcado sem o usuario ver o filtro)
        .onAppear { chosen = (model.multiRemovalPreset.isEmpty && model.activeUI == .classic ? model.criteria.tools : model.multiRemovalPreset).intersection(tools); model.multiRemovalPreset = [] }
        .task(id: chosen) {
            loading = true
            let p = await model.multiToolPlans(items, tools: chosen.sorted())
            guard !Task.isCancelled else { return }   // selecao mudou no meio: o plano velho nao pode aparecer
            plans = p; loading = false
        }
    }

    private func bind(_ a: ToolRemovalPlan.Action) -> Binding<Bool> {
        Binding(get: { include.contains(a) }, set: { if $0 { include.insert(a); if a == .removeLink { include.insert(.removeBrokenLink) } } else { include.remove(a); if a == .removeLink { include.remove(.removeBrokenLink) } } })
    }
}
