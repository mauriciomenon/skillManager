import SwiftUI
import SkillCore

extension LinkRefusal.Why {
    /// Motivo em linguagem de gente (o enum cru nao diz ao usuario o que fazer).
    var explanation: String {
        switch self {
        case .notASymlink: "é uma pasta real: o app nunca toca em conteúdo seu"
        case .outsideAllowedRoots: "fora das pastas conhecidas ou aprovadas"
        case .targetMissing: "a skill não existe mais no depósito"
        case .rootIsAlias: "a pasta da ferramenta é um atalho para o depósito"
        case .readsDepotDirectly: "a ferramenta lê o depósito direto: não existe link dela para remover"
        case .exists: "já existe algo nesse caminho"
        case .changedSincePlan: "o disco mudou desde o plano; reabra a ação"
        case .sharedWithAllowedTool: "uma ferramenta permitida usa este mesmo link: removê-lo tiraria a skill dela também"
        }
    }
}

// MARK: Aprovacao do plano: o usuario ve EXATAMENTE o que vai mudar antes de qualquer escrita.
struct ProposalSheet: View {
    let model: Model
    let proposal: Model.Proposal
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(proposal.title).font(.title3.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if proposal.plan.steps.isEmpty { Text("Nada a fazer: nenhum passo é seguro.").foregroundStyle(skin.muted) }
                    ForEach(Array(proposal.plan.steps.enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(s.kind == .remove ? "Remover link" : s.kind == .replace ? "Reapontar link" : "Criar link", systemImage: s.kind == .remove ? "minus.circle" : "arrow.triangle.2.circlepath")
                                .font(.callout.weight(.medium))
                            Text(s.path).font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled)
                            if let t = s.target { Text("→ \(t)").font(.caption.monospaced()).foregroundStyle(skin.muted) }
                        }
                    }
                    if !proposal.plan.refused.isEmpty {
                        Divider()
                        Text("Não será feito (\(proposal.plan.refused.count))").font(.caption.weight(.semibold)).foregroundStyle(skin.warn)
                        ForEach(Array(proposal.plan.refused.enumerated()), id: \.offset) { _, r in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(URL(fileURLWithPath: r.path).deletingLastPathComponent().path).font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                                Text(r.why.explanation).font(.caption).foregroundStyle(skin.muted)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 120, maxHeight: 320)
            Text("Só links são alterados. Pastas reais nunca. Dá para desfazer logo depois.").font(.caption).foregroundStyle(skin.muted)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar") { model.applyProposal(proposal); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(proposal.plan.steps.isEmpty)
            }
        }
        .padding(20).frame(width: 520).modifier(Themed(skin: skin))
    }
}

// MARK: Editor da regra "so estas ferramentas"
struct RestrictionSheet: View {
    let model: Model
    let group: [CatalogItem]
    @State private var picked: Set<String>
    @State private var filter = ""
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    init(model: Model, group: [CatalogItem]) {
        self.model = model; self.group = group
        _picked = State(initialValue: group.count == 1 ? Set(group[0].restrictedTo ?? []) : [])
    }

    private var specs: [HarnessSpec] {
        let all = Harnesses.everything.sorted { $0.name.lowercased() < $1.name.lowercased() }
        return filter.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(filter) || $0.id.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(group.count == 1 ? "Onde “\(group[0].name)” pode aparecer" : "Onde \(group.count) skills podem aparecer").font(.title3.weight(.semibold))
            Text("Marque as ferramentas permitidas. Qualquer outra que a enxergue vira alerta em “Fora da regra”.").font(.caption).foregroundStyle(skin.muted)
            TextField("Filtrar ferramentas", text: $filter).textFieldStyle(.roundedBorder)
            HStack {   // atua so sobre o que o filtro mostra
                Button("Todas") { picked.formUnion(specs.map(\.id)) }
                Button("Nenhuma") { picked.subtract(specs.map(\.id)) }
                Button("Inverter") { picked = picked.symmetricDifference(Set(specs.map(\.id))) }
                Spacer()
                Text("\(picked.count) marcada(s)").font(.caption).foregroundStyle(skin.muted)
            }.controlSize(.small)
            List(specs, id: \.id) { s in
                Toggle(isOn: Binding(get: { picked.contains(s.id) }, set: { if $0 { picked.insert(s.id) } else { picked.remove(s.id) } })) {
                    HStack { Text(s.name); Text(s.id).font(.caption).foregroundStyle(skin.muted) }
                }
            }.frame(height: 260).scrollContentBackground(.hidden)
            HStack {
                if group.contains(where: { $0.restrictedTo != nil }) { Button("Remover restrição", role: .destructive) { model.setRestriction(group, tools: nil); dismiss() } }
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salvar") { model.setRestriction(group, tools: picked.sorted()); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
            }
        }
        .padding(20).frame(width: 460).modifier(Themed(skin: skin))
    }
}

// MARK: Recuperacao: skills que o lock conhece, o deposito perdeu, e que existem em outro lugar da maquina
struct CandidateRow: View {
    let model: Model
    let c: RestoreCandidate
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: c.verified ? "checkmark.seal.fill" : "questionmark.circle").foregroundStyle(c.verified ? skin.ok : skin.warn)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.verified ? "Cópia verificada · \(c.tool)" : "Cópia NÃO verificada · \(c.tool)").font(.callout.weight(.medium))
                Text(c.source).font(.caption.monospaced()).foregroundStyle(skin.muted).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if !c.verified { Text("O conteúdo não bate com o hash do lock: pode ser outra versão.").font(.caption).foregroundStyle(skin.warn) }
            }
            Spacer(minLength: 8)
            if c.verified { Button("Restaurar") { model.restore(c) } }
            else { Button("Restaurar mesmo assim…") { model.restoring = c } }
        }
    }
}

struct RecoveryView: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin

    var body: some View {
        List {
            Section {
                Text("Skills que o lock do npx skills ainda conhece, mas que sumiram do depósito e têm cópia em outra pasta. Cópia verificada = o conteúdo bate com o hash do lock. O app copia e nunca sobrescreve.")
                    .font(.caption).foregroundStyle(skin.muted)
            }
            ForEach(model.lostNames, id: \.self) { name in
                Section(name) {
                    ForEach(model.lost[name] ?? [], id: \.source) { CandidateRow(model: model, c: $0) }
                    if model.lost[name] == nil, let o = model.origin(ofLost: name) {
                        Text("Sem cópia local. Reinstale com:").font(.caption).foregroundStyle(skin.muted)
                        Text("npx skills add \(o) -g").font(.callout.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
        .listStyle(.inset).scrollContentBackground(.hidden)
        .overlay {
            if model.lostNames.isEmpty { ContentUnavailableView("Nada a recuperar", systemImage: "checkmark.circle", description: Text("O depósito tem tudo o que o lock conhece (ou não há cópia em outro lugar).")) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { StatusBar(model: model) }
        .navigationSplitViewColumnWidth(min: 340, ideal: 520)
    }
}
