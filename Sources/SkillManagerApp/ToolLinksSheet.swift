import SwiftUI
import SkillCore

/// "Ferramentas desta skill": marca/desmarca em quais ferramentas a skill aparece. Ligar = atalho da pasta global na pasta da
/// ferramenta; desligar = remover so o atalho. Nada muda aqui: "Revisar" gera o plano e a folha de aprovacao (com desfazer) aplica.
struct ToolLinksSheet: View {
    let model: Model
    let opened: CatalogItem
    init(model: Model, item: CatalogItem) { self.model = model; self.opened = item }
    /// Estado ATUAL da skill (desligar/religar na config muda o item; a copia de quando a folha abriu ficaria velha).
    private var item: CatalogItem { model.items.first { $0.id == opened.id } ?? opened }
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
    /// Fora da restricao ("so estas ferramentas"): ligar criaria na hora o alerta "fora da regra". O plano tambem recusa.
    private func outside(_ t: String) -> Bool {
        guard let only = item.restrictedTo else { return false }
        return !only.contains(String(t.split(separator: ":").first ?? Substring(t)))
    }
    private var add: Set<String> { on.subtracting(initial).subtracting(direct).filter { !outside($0) } }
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
                    }.disabled(direct.contains(t) || (outside(t) && !initial.contains(t)))
                    Spacer()
                    if direct.contains(t), let fam = Model.configFamily(t) {
                        let off = model.isConfigOff(item, fam)
                        Text(off ? "lê a pasta global; desligada na config" : "lê a pasta global direto").font(.caption).foregroundStyle(off ? skin.warn : skin.muted)
                        Button(off ? "Religar no \(Model.configName(fam))" : "Desligar só no \(Model.configName(fam))") { model.setConfigOff([item], family: fam, off: !off) }
                            .controlSize(.small).disabled(!off && item.isProtected)
                    }
                    else if direct.contains(t) { Text("lê a pasta global direto").font(.caption).foregroundStyle(skin.muted) }
                    else if outside(t) && !initial.contains(t) { Text("fora da restrição").font(.caption).foregroundStyle(skin.muted) }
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
