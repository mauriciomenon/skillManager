import SwiftUI
import SkillCore

/// Restaurar configs das ferramentas a partir de um backup: mostra, por arquivo, o que muda (- sai / + entra) e so grava os marcados.
/// O estado atual de cada arquivo e guardado antes (outro backup), entao restaurar tambem pode ser desfeito pela mesma tela.
struct ConfigRestoreSheet: View {
    let model: Model
    let row: Model.BackupRow
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ConfigRestore.Entry] = []
    @State private var chosen: Set<String> = []
    @State private var error: String?
    @State private var open: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Restaurar configs de \(row.date.formatted(date: .abbreviated, time: .shortened))").font(.title3.weight(.semibold))
            Text("Só os arquivos que mudaram desde este backup aparecem. Antes de gravar, o app guarda o estado atual (dá para voltar por aqui mesmo). Reinicie a ferramenta depois.")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.caption).foregroundStyle(skin.bad) }
            if entries.isEmpty && error == nil { Text("Nada a restaurar: os arquivos atuais são iguais aos do backup.").foregroundStyle(skin.muted) }
            List(entries) { e in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Toggle(e.rel, isOn: Binding(get: { chosen.contains(e.id) }, set: { if $0 { chosen.insert(e.id) } else { chosen.remove(e.id) } }))
                            .disabled(e.currentMissing)
                        Text("−\(e.removed) +\(e.added)").font(.caption.monospacedDigit()).foregroundStyle(skin.muted)
                        if e.currentMissing { Text("arquivo atual não existe mais").font(.caption).foregroundStyle(skin.warn) }
                        Spacer()
                        Button(open == e.id ? "Esconder diff" : "Ver diff") { open = open == e.id ? nil : e.id }.controlSize(.small)
                    }
                    if open == e.id {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(e.diff.enumerated()), id: \.offset) { _, l in
                                    Text(l).font(.caption.monospaced()).foregroundStyle(l.hasPrefix("+") ? skin.ok : skin.bad).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                if e.removed + e.added > e.diff.count { Text("… e mais \(e.removed + e.added - e.diff.count) linha(s)").font(.caption).foregroundStyle(skin.muted) }
                            }.textSelection(.enabled)
                        }.frame(height: 220).background(skin.panel)
                    }
                }
            }.frame(minHeight: 280)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restaurar \(chosen.count)") { model.restoreConfigs(entries.filter { chosen.contains($0.id) }); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
        .padding(20).frame(width: 760, height: 560)
        .task {
            // backup que nao confere com o proprio manifesto (truncado/alterado) nunca e oferecido, venha de onde vier o pedido
            let v = row.verification
            if v.manifestCorrupt || (v.hasManifest && !v.isOK) { error = "este backup não confere com o manifesto dele: \(v.summary). Nada será gravado."; return }
            let home = FileManager.default.homeDirectoryForCurrentUser, snap = row.url
            do { entries = try await Task.detached { try ConfigRestore.plan(snapshot: snap, home: home) }.value }
            catch { self.error = "backup ilegível (nada será gravado): \(error)" }
        }
    }
}

extension Model {
    /// Grava pela fila unica de config (nunca ao mesmo tempo que outra edicao); backup do atual na pasta de backups de configs.
    func restoreConfigs(_ entries: [ConfigRestore.Entry]) {
        guard !entries.isEmpty else { return }
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("tool-configs"))
        let home = FileManager.default.homeDirectoryForCurrentUser
        Task {
            do {
                try await configWriter.run { try ConfigRestore.apply(entries, home: home, backup: backup) }
                note("\(entries.count) config(s) restaurada(s): \(entries.map(\.rel).joined(separator: ", ")). Reinicie as ferramentas.")
                await logSafely("info", "configs restauradas: \(entries.map(\.rel).joined(separator: ", "))")
            } catch { note("restauração de config parou: \(error)") }
            await loadConfigRefs(); await loadClaudePlugins(); await refreshBackups()   // settings.json restaurado muda enabledPlugins
        }
    }
}
