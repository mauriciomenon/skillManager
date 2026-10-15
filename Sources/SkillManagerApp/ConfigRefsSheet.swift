import SwiftUI
import SkillCore

/// Entradas POR SKILL na config de uma ferramenta. Pre-marca so o que e certo (Codex: o SKILL.md do caminho nao existe).
/// Claude: nome nao achado no disco pode ser skill EMBUTIDA do Claude Code; tirar o "off" a religaria. Fica desmarcado, o usuario decide.
struct ConfigRefsSheet: View {
    let model: Model
    let tool: String
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []

    private var refs: [ConfigRef] { model.configRefs.filter { $0.tool == tool } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Entradas de skills na config de \(tool)").font(.title3.weight(.semibold))
            if let f = refs.first?.file { Text(f).font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled) }
            Text(tool == "codex"
                 ? "Cada entrada liga ou desliga uma skill pelo caminho do SKILL.md. Entrada cujo arquivo não existe mais é sobra de skill removida."
                 : tool == "claude-code"
                 ? "Cada entrada desliga (\"off\") uma skill pelo nome. Nome não encontrado no disco pode ser sobra de skill removida OU uma skill embutida do próprio Claude Code: remover a entrada religaria a embutida."
                 : "Cada entrada desliga uma skill pelo nome no \(Model.configFile(tool)) do \(Model.configName(tool)). Nome não visto por esta ferramenta pode ser sobra ou skill embutida: remover a entrada a religa.")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            List(refs) { r in
                let row = VStack(alignment: .leading, spacing: 1) {
                    Text(r.key).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).help(r.key)
                    Text(r.kind == .ignoredLocation ? "pasta ignorada (só leitura: edite \(URL(fileURLWithPath: r.file).lastPathComponent) à mão)"
                         : r.orphan ? (tool == "codex" ? "SKILL.md não existe mais" : "não encontrada no disco (sobra ou embutida)") : "skill existe · \(r.value)")
                        .font(.caption).foregroundStyle(r.orphan ? skin.warn : skin.muted)
                }
                // pasta ignorada do Copilot: o app nao a edita (sem caixa "Remover")
                if r.kind == .ignoredLocation { row } else {
                    Toggle(isOn: Binding(get: { chosen.contains(r.id) }, set: { if $0 { chosen.insert(r.id) } else { chosen.remove(r.id) } })) { row }
                }
            }.frame(minHeight: 260)
            HStack {
                Button("Marcar órfãs certas") { chosen = Set(refs.filter { $0.orphan && $0.kind == .codexSkillPath }.map(\.id)) }.disabled(tool != "codex")
                Button("Desmarcar") { chosen = [] }
                Spacer()
                Text("Backup antes; só as linhas marcadas saem.").font(.caption).foregroundStyle(skin.muted)
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Remover \(chosen.count) entrada(s)") { model.cleanConfigRefs(refs.filter { chosen.contains($0.id) }); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }.controlSize(.small)
        }
        .padding(20).frame(width: 640, height: 520)
        .onAppear { chosen = Set(refs.filter { $0.orphan && $0.kind == .codexSkillPath }.map(\.id)) }
    }
}
