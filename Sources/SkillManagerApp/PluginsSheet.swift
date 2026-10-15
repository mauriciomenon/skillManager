import SwiftUI
import SkillCore

/// Liga/desliga PLUGINS inteiros do Claude Code (`enabledPlugins` no settings.json). As mudancas so sao gravadas em "Aplicar",
/// numa edicao com backup; as pastas dos plugins nunca sao tocadas. O Claude so le de novo ao reiniciar.
struct PluginsSheet: View {
    let model: Model
    /// Aba da interface nova (nao folha): `dismiss()` ali FECHAVA a janela inteira (caca de 15/10). Na aba: descartar/aplicar
    /// so limpa as marcacoes.
    var inTab = false
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var wanted: [String: Bool] = [:]
    @State private var search = ""

    private var changes: [String: Bool] {
        wanted.filter { k, v in model.claudePlugins.first { $0.id == k }?.enabled != v }
    }
    private var shown: [(id: String, enabled: Bool)] {
        search.isEmpty ? model.claudePlugins : model.claudePlugins.filter { $0.id.localizedCaseInsensitiveContains(search) }
    }
    private func skills(_ id: String) -> Int {
        let name = String(id.split(separator: "@").first ?? Substring(id))
        return model.items.filter { $0.kind == .plugin && $0.provenance == .plugin(name) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plugins do Claude").font(.title3.weight(.semibold))
            Text("Desligar um plugin tira do Claude todas as skills, comandos e hooks dele. Nada é apagado; só o settings.json muda (com backup antes). Reinicie o Claude Code para valer.")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Buscar plugin", text: $search).textFieldStyle(.roundedBorder)
                Button("Ligar todos") { for p in shown { wanted[p.id] = true } }
                Button("Desligar todos") { for p in shown { wanted[p.id] = false } }
            }.controlSize(.small)
            List(shown, id: \.id) { p in
                Toggle(isOn: Binding(get: { wanted[p.id] ?? p.enabled }, set: { wanted[p.id] = $0 })) {
                    HStack {
                        Text(p.id)
                        let n = skills(p.id)
                        if n > 0 { Text("\(n) skill(s)").font(.caption).foregroundStyle(skin.muted) }
                        if let w = wanted[p.id], w != p.enabled { Text(w ? "vai ligar" : "vai desligar").font(.caption).foregroundStyle(skin.warn) }
                    }
                }
            }.frame(height: 360)
            HStack {
                Text("\(model.claudePlugins.filter(\.enabled).count) de \(model.claudePlugins.count) ligados").font(.caption).foregroundStyle(skin.muted)
                Spacer()
                if inTab {
                    Button("Descartar marcações") { wanted = [:] }.disabled(changes.isEmpty)
                    Button("Aplicar (\(changes.count))") { model.setClaudePlugins(changes); wanted = [:] }.disabled(changes.isEmpty)
                } else {
                    Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Aplicar (\(changes.count))") { model.setClaudePlugins(changes); dismiss() }
                        .keyboardShortcut(.defaultAction).disabled(changes.isEmpty)
                }
            }
        }
        .padding(20).frame(maxWidth: inTab ? .infinity : 620, alignment: .leading).frame(width: inTab ? nil : 620)
        .task { await model.loadClaudePlugins() }
    }
}
