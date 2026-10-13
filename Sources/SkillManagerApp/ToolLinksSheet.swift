import SwiftUI
import SkillCore

/// "Ferramentas desta skill": marca/desmarca em quais ferramentas a skill aparece. Ligar = atalho da pasta global na pasta da
/// ferramenta; desligar = remover so o atalho. Nada muda aqui: "Revisar" gera o plano e a folha de aprovacao (com desfazer) aplica.
struct ToolLinksSheet: View {
    let model: Model
    let item: CatalogItem
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var on: Set<String> = []
    @State private var query = ""

    /// Ferramentas que leem a pasta global DIRETO: sempre veem a skill, nao ha atalho para criar/remover.
    private var direct: Set<String> {
        let depot = LockFile.standard().skillsDir.resolvingSymlinksInPath().path
        return Set((model.detail?.exposures ?? []).compactMap { e -> String? in
            guard let p = e["path"]?.string, let t = e["tool"]?.string else { return nil }
            return URL(fileURLWithPath: p).deletingLastPathComponent().resolvingSymlinksInPath().path == depot ? t : nil
        })
    }
    private var initial: Set<String> { Set(item.harnesses) }
    private var add: Set<String> { on.subtracting(initial).subtracting(direct) }
    private var remove: Set<String> { initial.subtracting(on).subtracting(direct) }
    private var shown: [String] { model.tools.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ferramentas de “\(item.name)”").font(.title3.weight(.semibold))
            Text("Marcada = a ferramenta vê a skill. Ligar cria um atalho para a pasta global; desligar remove só o atalho (a pasta global e cópias reais nunca são apagadas).")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            if let only = item.restrictedTo { Label("Restrita a: \(only.joined(separator: ", ")).", systemImage: "lock").font(.caption).foregroundStyle(skin.warn) }
            HStack {
                TextField("Filtrar ferramentas", text: $query).textFieldStyle(.roundedBorder)
                Button("Marcar todas") { on.formUnion(shown) }
                Button("Desmarcar todas") { on.subtract(shown.filter { !direct.contains($0) }) }
            }.controlSize(.small)
            List(shown, id: \.self) { t in
                HStack {
                    Toggle(isOn: Binding(get: { on.contains(t) || direct.contains(t) }, set: { if $0 { on.insert(t) } else { on.remove(t) } })) {
                        Text(t)
                    }.disabled(direct.contains(t))
                    Spacer()
                    if direct.contains(t) { Text("lê a pasta global direto").font(.caption).foregroundStyle(skin.muted) }
                    else if add.contains(t) { Text("vai ligar").font(.caption).foregroundStyle(skin.ok) }
                    else if remove.contains(t) { Text("vai desligar").font(.caption).foregroundStyle(skin.warn) }
                }
            }
            .frame(minHeight: 260)
            HStack {
                Text("Ligar \(add.count) · desligar \(remove.count)").font(.callout.monospacedDigit())
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Revisar…") { model.proposeToolLinks(item, add: add, remove: remove) }
                    .keyboardShortcut(.defaultAction).disabled(add.isEmpty && remove.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 560)
        .onAppear { on = initial }
    }
}
