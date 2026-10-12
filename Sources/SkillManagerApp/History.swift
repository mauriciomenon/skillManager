import SwiftUI
import SkillCore

/// O que o app FEZ (diario duravel: nao e podado) e o que deu errado (log ciclico). Somente leitura.
struct HistoryView: View {
    @Bindable var model: Model
    @State private var tab = 0
    @State private var filter = ""
    @Environment(\.skin) private var skin

    private var actions: [Database.Row] {
        filter.isEmpty ? model.recoveries : model.recoveries.filter { r in
            ["kind", "skill", "result", "error", "source_path", "dest_path"].contains { (r[$0]?.string ?? "").localizedCaseInsensitiveContains(filter) }
        }
    }
    private var logs: [Database.Row] {
        filter.isEmpty ? model.logRows : model.logRows.filter { (($0["msg"]?.string ?? "") + ($0["level"]?.string ?? "")).localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $tab) { Text("Ações (\(model.recoveries.count))").tag(0); Text("Log (\(model.logRows.count))").tag(1) }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 240)
                TextField("Filtrar", text: $filter).textFieldStyle(.roundedBorder)
            }.padding(.horizontal, 12).padding(.vertical, 8).background(skin.bg).overlay(alignment: .bottom) { Divider() }
            List {
                if tab == 0 { ForEach(Array(actions.enumerated()), id: \.offset) { _, r in actionRow(r) } }
                else { ForEach(Array(logs.enumerated()), id: \.offset) { _, r in logRow(r) } }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            .overlay { if (tab == 0 ? actions.isEmpty : logs.isEmpty) { ContentUnavailableView("Nada registrado", systemImage: "clock", description: Text(filter.isEmpty ? "Ações do app aparecem aqui." : "Nada combina com o filtro.")) } }
            StatusBar(model: model)
        }
        .navigationSplitViewColumnWidth(min: 460, ideal: 640)
    }

    private func actionRow(_ r: Database.Row) -> some View {
        let result = r["result"]?.string ?? "?"
        let bad = ["refused", "suspect"].contains(result) || r["error"]?.string != nil
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(bad ? skin.warn : skin.ok).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(r["kind"]?.string ?? "?").font(.callout.weight(.medium))
                    Text(r["skill"]?.string ?? "").font(.callout)
                    Spacer()
                    Text(result).font(.caption).foregroundStyle(bad ? skin.warn : skin.muted)
                }
                if let p = r["dest_path"]?.string ?? r["source_path"]?.string { Text(p).font(.caption.monospaced()).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.middle) }
                if let e = r["error"]?.string { Text(e).font(.caption).foregroundStyle(skin.warn).lineLimit(2) }
                Text(r["ts"]?.string ?? "").font(.caption2).foregroundStyle(skin.muted)
            }
        }
    }

    private func logRow(_ r: Database.Row) -> some View {
        let lvl = r["level"]?.string ?? "info"
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(lvl.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(lvl == "error" ? skin.bad : skin.muted).frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(r["msg"]?.string ?? "").font(.callout).textSelection(.enabled)
                Text(r["ts"]?.string ?? "").font(.caption2).foregroundStyle(skin.muted)
            }
        }
    }
}
