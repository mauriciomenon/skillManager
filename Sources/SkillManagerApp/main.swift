import SwiftUI
import SkillCore

/// Estado da UI. Todo trabalho pesado (scan/sqlite) roda em Task fora da main; a view so renderiza `rows`.
@MainActor @Observable final class Model {
    var rows: [Database.Row] = []
    var query = ""
    var palette = Palette.all[1]
    var status = "pronto"
    private var db: Database?

    func start() async {
        do {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SkillManager")
            let db = try Database(path: dir.appendingPathComponent("skills.db").path)
            self.db = db
            await rescan()
        } catch { status = "erro: \(error)" }
    }

    func rescan() async {
        guard let db else { return }
        status = "escaneando..."
        let home = FileManager.default.homeDirectoryForCurrentUser
        let lock = LockFile.standard()
        // ponytail: roots fixos; descobrir os ~79 harnesses por convencao (~/.<x>/skills) e o proximo passo.
        // Ordem importa: o deposito canonico primeiro (dedupe por caminho real mantem o primeiro).
        let roots = [Root(tool: "agents", url: lock.skillsDir), Root(tool: "claude", url: home.appendingPathComponent(".claude/skills")),
                     Root(tool: "codex", url: home.appendingPathComponent(".codex/skills"))]
        let pluginBase = home.appendingPathComponent(".claude/plugins")
        let backup = Backup(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkillManager/backups"))
        struct Scan: Sendable { var infos: [SkillInfo]; var origins: [String: String]; var hashes: [String: String]
            var snapshot: LockFile.Snapshot?; var lock: LockFile.Integrity; var unreadable: [String]; var backupError: String?
            var exposures: [Exposure] }
        let prev = (try? await db.setting("lock_count")).flatMap { $0 }.flatMap(Int.init)
        let s = await Task.detached(priority: .userInitiated) { () -> Scan in
            // Disco (plugins, scan, lock, backup) fora da main thread.
            let all = roots + Scanner.pluginRoots(under: pluginBase)
            let integrity = lock.integrity(previousCount: prev)
            var origins: [String: String] = [:], hashes: [String: String] = [:], backupError: String?, snap: LockFile.Snapshot?
            if case .ok = integrity, let e = try? lock.entries() {
                origins = e.compactMapValues { $0["source"] as? String }
                hashes = e.compactMapValues { $0["skillFolderHash"] as? String }
                snap = try? lock.snapshot()
                do { _ = try backup.dailyIfDue([lock.url]) } // so faz backup de lock VALIDO
                catch { backupError = "\(error)" }
            }
            return Scan(infos: Scanner.scan(all), origins: origins, hashes: hashes, snapshot: snap, lock: integrity,
                        unreadable: Scanner.unreadable(all).map(\.url.path), backupError: backupError,
                        exposures: Scanner.exposures(all))
        }.value
        do {
            if let e = s.backupError { try await db.log("error", "backup do lock falhou: \(e)") } // visivel no log, nao silencioso
            // Scan INCOMPLETO nao substitui o inventario. Lock suspeito NAO impede o scan: o inventario vem do disco e a
            // origem vem da ULTIMA EVIDENCIA BOA (lock_evidence); a evidencia so e escrita com lock integro.
            if !s.unreadable.isEmpty { try await db.log("error", "scan abortado, roots ilegiveis: \(s.unreadable)"); status = "scan abortado (root ilegivel)"; return }
            if case .ok = s.lock {
                try await db.ingest(s.infos, origins: s.origins, hashes: s.hashes, lock: s.snapshot, exposures: s.exposures)
                status = "\(s.infos.count) skills"
            } else {
                let k = try await db.knownProvenance()
                try await db.ingest(s.infos, origins: k.origins, hashes: k.hashes, exposures: s.exposures)
                try await db.log("error", "lock suspeito: \(s.lock); origens vieram da evidencia")
                status = "LOCK SUSPEITO (\(s.lock)) — nao rode npx skills; origens da ultima evidencia boa"
            }
            rows = try await db.skills()
        } catch { status = "erro: \(error)" }
    }
}

struct ContentView: View {
    @State var model = Model()
    var body: some View {
        NavigationSplitView {
            List(Palette.all) { p in Button(p.name) { model.palette = p } }.frame(minWidth: 160)
        } detail: {
            List(model.rows.indices, id: \.self) { i in
                let r = model.rows[i]
                HStack {
                    Text(r["name"]?.string ?? "?")
                    Spacer()
                    Text(r["origin"]?.string ?? "local").foregroundStyle(.secondary)
                    Text(r["health"]?.string ?? "")
                }
            }
            .searchable(text: $model.query)
            .safeAreaInset(edge: .bottom) { Text(model.status).font(.caption).padding(4) }
        }
        .task { await model.start() }
    }
}

@main struct SkillManagerApp: App {
    var body: some Scene { WindowGroup("Skill Manager") { ContentView() } }
}
