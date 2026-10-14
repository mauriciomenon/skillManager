import SwiftUI
import SkillCore

/// O que o app FEZ (diario duravel: nao e podado) e o que deu errado (log ciclico). Somente leitura.
struct HistoryView: View {
    @Bindable var model: Model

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
                Picker("", selection: $model.historyTab) { Text("Ações (\(model.recoveries.count))").tag(0); Text("Log (\(model.logRows.count))").tag(1); Text("Backups (\(model.backupRows.count))").tag(2); Text("Evolução").tag(3) }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 460)
                TextField("Filtrar", text: $filter).textFieldStyle(.roundedBorder)
            }.padding(.horizontal, 12).padding(.vertical, 8).background(skin.bg).overlay(alignment: .bottom) { Divider() }
            if model.historyTab == 3 { StatsChartView(model: model) } else {
            List {
                if model.historyTab == 0 { ForEach(Array(actions.enumerated()), id: \.offset) { _, r in actionRow(r) } }
                else if model.historyTab == 1 { ForEach(Array(logs.enumerated()), id: \.offset) { _, r in logRow(r) } }
                else {
                    Section { HStack { Button("Fazer backup agora") { model.backupNow() }; Button("Reverificar") { Task { await model.refreshBackups() } }; Spacer() }.controlSize(.small) }
                    Section {
                        HStack(spacing: 16) {
                            Stepper("Backup automático a cada \(model.backupIntervalHours) h", value: Binding(get: { model.backupIntervalHours }, set: { model.setBackupPolicy(hours: $0, keep: model.backupKeep) }), in: 1...24).fixedSize()
                            Stepper("Manter \(model.backupKeep) cópias", value: Binding(get: { model.backupKeep }, set: { model.setBackupPolicy(hours: model.backupIntervalHours, keep: $0) }), in: 1...365).fixedSize()
                            Spacer()
                        }.controlSize(.small)
                        Text("Vale para o lock, o estado do app e as configs das ferramentas. No máximo 24 h (pelo menos um por dia).").font(.caption).foregroundStyle(skin.muted)
                    }
                    Section { Text("Cada backup guarda o hash de cada arquivo. “Verificado” prova que está completo; “Ensaiar” restaura numa pasta temporária para provar que funciona. Só um backup verificado deveria ser a sua cópia boa.").font(.caption).foregroundStyle(skin.muted) }
                    ForEach(model.backupRows) { backupRow($0) }
                }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            .confirmationDialog("Restaurar o lock deste backup?", isPresented: Binding(get: { model.confirmingLockRestore != nil }, set: { if !$0 { model.confirmingLockRestore = nil } }),
                                titleVisibility: .visible, presenting: model.confirmingLockRestore) { row in
                Button("Restaurar lock", role: .destructive) { model.restoreLock(from: row) }
                Button("Cancelar", role: .cancel) { model.confirmingLockRestore = nil }
            } message: { row in
                Text("O lock atual é guardado antes (dá para voltar). Origem: \(row.url.lastPathComponent)"
                     + (row.verification.hasManifest ? "" : "\n\nATENÇÃO: este backup é antigo e NÃO tem manifesto; não há prova de que esteja completo. Só restaure se você confia nele."))
            }
            .overlay { if (model.historyTab == 0 ? actions.isEmpty : model.historyTab == 1 ? logs.isEmpty : model.backupRows.isEmpty) { ContentUnavailableView("Nada registrado", systemImage: "clock", description: Text(filter.isEmpty ? "Ações do app aparecem aqui." : "Nada combina com o filtro.")) } }
            }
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

    private func backupRow(_ b: Model.BackupRow) -> some View {
        let v = b.verification
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: v.isOK ? "checkmark.shield.fill" : "exclamationmark.shield.fill").foregroundStyle(v.isOK ? skin.ok : (v.hasManifest ? skin.bad : skin.warn))
                Text(b.kind == "lock" ? "Lock" : b.kind == "configs" ? "Configs das ferramentas" : "Estado").font(.callout.weight(.medium))
                Text(b.date.formatted(date: .abbreviated, time: .shortened)).font(.callout)
                Spacer()
                if let r = b.rehearsal { Label(r ? "ensaio ok" : "ensaio falhou", systemImage: r ? "checkmark" : "xmark").font(.caption).foregroundStyle(r ? skin.ok : skin.bad) }
                if b.kind == "configs" {
                    Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([b.url]) }.controlSize(.small)
                    Button("Restaurar…") { model.restoringConfigs = b }.controlSize(.small).disabled(v.manifestCorrupt || (v.hasManifest && !v.isOK))
                }
                else { Button("Ensaiar") { model.rehearse(b) }.controlSize(.small) }
                if b.kind == "lock" { Button("Restaurar…") { model.confirmingLockRestore = b }.controlSize(.small).disabled(v.manifestCorrupt || (v.hasManifest && !v.isOK)) }
            }
            Text(v.summary).font(.caption).foregroundStyle(v.isOK ? skin.muted : (v.hasManifest ? skin.bad : skin.warn))
            Text(b.url.lastPathComponent).font(.caption2.monospaced()).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.middle)
        }.padding(.vertical, 2)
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
