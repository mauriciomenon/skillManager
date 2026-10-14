import SwiftUI
import SkillCore

/// Interface NOVA, aba Recuperacao: o que esta no lixo do app (Application Support/SkillManager/trash), lido do diario em disco
/// (`journal.jsonl`, fora do banco). Devolver = mover de volta para onde estava, se o lugar estiver livre.
struct AppTrashView: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    @State private var items: [AppTrash.Entry] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Lixo do app: \(items.count) pasta(s)").font(.headline)
                Spacer()
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppTrash.root]) }
                Button("Recarregar") { Task { await load() } }
            }.controlSize(.small)
            Text("Pastas tiradas de ferramentas ou trocadas por atalho. O diário fica fora do banco: apagar o banco não perde o caminho de volta.")
                .font(.caption).foregroundStyle(skin.muted)
            if let error { Text(error).font(.caption).foregroundStyle(skin.bad).textSelection(.enabled) }
            ForEach(items.prefix(50), id: \.to) { e in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(URL(fileURLWithPath: e.from).lastPathComponent).font(.callout.weight(.medium))
                        Text("\(e.reason) · \(e.at) · de \(e.from)").font(.caption).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Devolver") { Task { await restore(e) } }.controlSize(.small)
                }
            }
            if items.count > 50 { Text("e mais \(items.count - 50) (veja no Finder)").font(.caption).foregroundStyle(skin.muted) }
        }
        .padding(12)
        .task(id: model.scansApplied) { await load() }   // remover/desfazer termina com rescan: a lista acompanha
    }

    private func load() async {
        do { items = try await Task.detached { try AppTrash.pending() }.value; error = nil }
        catch { self.error = "diário do lixo ilegível: \(error)" }   // ilegivel != vazio: diz, e mantem a lista anterior
    }

    private func restore(_ e: AppTrash.Entry) async {
        guard let db = model.db else { return }
        do {
            let allowed = try await db.allowedRoots()
            try await Task.detached { try AppTrash.restore(e, allowed: allowed) }.value
            model.note("devolvida: \(URL(fileURLWithPath: e.from).lastPathComponent) → \(e.from)")
            await model.logSafely("info", "lixo do app: devolvida \(e.from)")
            await model.rescan()
        } catch AppTrash.RestoreRefused.occupied {
            error = "\(e.from) está ocupado (virou atalho?): use “Desfazer último” ou tire o atalho antes."
        } catch AppTrash.RestoreRefused.destinationNotAllowed {
            error = "\(e.from) não é uma pasta de skills conhecida: o app não devolve para lá (veja no Finder)."
        } catch { self.error = "não devolvida: \(error)" }
        await load()
    }
}
