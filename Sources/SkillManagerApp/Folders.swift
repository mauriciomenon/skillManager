import SwiftUI
import SkillCore

/// Pastas fora do catalogo: o app so ENCONTRA (lista nomes de pasta, nao le conteudo); nada entra no inventario ate o usuario aprovar.
/// Aprovar uma candidata a torna raiz escaneada; aprovar um projeto le so `.claude/skills`, `.agents/skills`... dentro dele.
struct FoldersView: View {
    @Bindable var model: Model
    /// Aba da interface nova: a janela ja tem a barra de status (duas barras = dois "Revisar…").
    var statusBar = true
    @State private var picked: Set<String> = []
    @Environment(\.skin) private var skin

    var body: some View {
        List {
            Section {
                Text("O app nunca varre o seu HOME. Estas pastas parecem guardar skills de ferramentas que o catálogo não conhece. Aprove só as que você reconhece: aprovada, ela passa a ser lida e seus links podem ser consertados.")
                    .font(.caption).foregroundStyle(skin.muted)
            }
            Section {
                HStack(spacing: 8) {
                    Button("Todas") { picked = Set(model.proposedFolders.map(\.id)) }.disabled(model.proposedFolders.isEmpty)
                    Button("Nenhuma") { picked = [] }.disabled(picked.isEmpty)
                    Button("Inverter") { picked = Set(model.proposedFolders.map(\.id)).subtracting(picked) }.disabled(model.proposedFolders.isEmpty)
                    Spacer()
                    Button("Aprovar \(picked.count)") { model.approveFolders(Array(picked)); picked = [] }
                        .buttonStyle(.borderedProminent).disabled(picked.isEmpty)
                }.controlSize(.small)
                if model.proposedFolders.isEmpty { Text("Nenhuma pasta nova encontrada.").foregroundStyle(skin.muted) }
                ForEach(model.proposedFolders) { f in
                    Toggle(isOn: Binding(get: { picked.contains(f.id) }, set: { if $0 { picked.insert(f.id) } else { picked.remove(f.id) } })) { row(f) }
                }
            } header: { Text("Encontradas (\(model.proposedFolders.count))") }

            Section {
                if model.approvedFolders.isEmpty { Text("Nada aprovado ainda.").foregroundStyle(skin.muted) }
                ForEach(model.approvedFolders) { f in
                    HStack { row(f); Button("Revogar", role: .destructive) { model.revokeFolder(f.path) }.controlSize(.small) }
                }
                Button { model.addProject() } label: { Label("Adicionar projeto…", systemImage: "plus.circle") }
            } header: { Text("Aprovadas (\(model.approvedFolders.count))") }
        }
        .listStyle(.inset).scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) { if statusBar { StatusBar(model: model) } }
        .navigationSplitViewColumnWidth(min: 460, ideal: 620)
    }

    private func row(_ f: RootProposal) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: f.kind == .project ? "folder.fill" : "terminal").foregroundStyle(skin.muted)
            VStack(alignment: .leading, spacing: 1) {
                Text(f.tool).font(.callout.weight(.medium))
                Text(f.path).font(.caption.monospaced()).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 6)
            if f.kind == .candidate { Text(f.skillCount.map { "\($0) skill(s)" } ?? "pasta ilegível").font(.caption).foregroundStyle(f.skillCount == nil ? skin.warn : skin.muted) }
        }
    }
}
