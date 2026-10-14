import SwiftUI
import SkillCore

/// Interface NOVA, aba Saude: os limites que decidem "nome longo", "descricao longa" e "descricao acima do limite" (STATUS 8). Padrao =
/// Agent Skills (64 / 1024) e 400 para "longa". Salvar grava nos ajustes do banco e reescaneia (os avisos sao calculados no scan).
struct LintRulesBar: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    @State private var draft = Lint()
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 18) {
                    Stepper("Nome: até \(draft.maxName)", value: $draft.maxName, in: 1...256)
                    Stepper("Descrição: até \(draft.maxDescription)", value: $draft.maxDescription, in: 1...10_000, step: 16)
                    Stepper("“Longa” acima de \(draft.heavyDescription)", value: $draft.heavyDescription, in: 1...max(1, draft.maxDescription), step: 10)
                }.fixedSize()
                HStack {
                    Button("Voltar ao padrão") { draft = Lint() }.disabled(draft == Lint())
                    Button("Salvar e reescanear") { model.saveLintRules(draft) }.disabled(draft == model.lint)
                    Text("O padrão Agent Skills é 64 para o nome e 1024 para a descrição; “longa” é só um aviso de custo de contexto.")
                        .font(.caption).foregroundStyle(skin.muted)
                }
            }.padding(.top, 4)
        } label: {
            Text("Regras de nome e descrição: nome ≤ \(model.lint.maxName), descrição ≤ \(model.lint.maxDescription), longa > \(model.lint.heavyDescription)")
                .font(.callout)
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .onAppear { draft = model.lint }
        .onChange(of: model.lint) { _, l in draft = l }
        .onChange(of: draft.maxDescription) { _, m in if draft.heavyDescription > m { draft.heavyDescription = m } }   // "longa" nunca passa do limite
    }
}

/// Aba Saude: copias identicas fora da pasta global (o modelo do usuario e global + atalho). So aparece quando ha alguma.
struct IdenticalCopiesBar: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    var body: some View {
        if model.identicalCopies > 0 {
            HStack {
                Image(systemName: "doc.on.doc").foregroundStyle(skin.warn)
                Text("\(model.identicalCopies) cópia(s) real(is) idêntica(s) à pasta global em pastas de ferramentas: cada uma fica velha na próxima atualização.")
                    .font(.callout)
                Spacer()
                Button("Trocar por atalho…") { model.openCopyToLink(nil) }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }
}

extension Model {
    func saveLintRules(_ l: Lint) {
        guard let db else { return }
        Task {
            do {
                try await db.setLintRules(l)
                lint = l
                note("regras salvas: nome ≤ \(l.maxName), descrição ≤ \(l.maxDescription), longa > \(l.heavyDescription); reescaneando")
                await logSafely("info", "lint: nome \(l.maxName), descricao \(l.maxDescription), longa \(l.heavyDescription)")
                await rescan()
            } catch { note("regras não salvas: \(error)") }
        }
    }
}
