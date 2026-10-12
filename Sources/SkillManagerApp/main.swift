import SwiftUI
import SkillCore

/// Estado da UI. Todo trabalho pesado (scan/sqlite) roda em Task fora da main; a view so renderiza `rows`.
@MainActor @Observable final class Model {
    var rows: [Database.Row] = []
    var query = ""
    var palette = Palette.all[1]
    var status = "pronto"
    private var db: Database?
    private var generation = 0   // descarta resultado de scan antigo quando dois rescans se sobrepoem

    /// Busca fuzzy simples por nome (regex/ajuste de fuzziness na UI vem depois).
    var visible: [Database.Row] {
        guard !query.isEmpty else { return rows }
        let hit = Set(Search.run(rows.map { $0["name"]?.string ?? "" }, query: query, mode: .fuzzy(tolerance: 0.5)))
        return rows.filter { hit.contains($0["name"]?.string ?? "") }
    }

    func start() async {
        do {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SkillManager")
            let db = try Database(path: dir.appendingPathComponent("skills.db").path)
            self.db = db
            rows = try await db.skills(limit: 5000)  // ultimo estado conhecido aparece ANTES do scan e sobrevive a scan abortado
            await rescan()
        } catch { status = "erro: \(error)" }
    }

    func rescan() async {
        guard let db else { return }
        generation += 1
        let gen = generation
        status = "escaneando..."
        let home = FileManager.default.homeDirectoryForCurrentUser
        let lock = LockFile.standard()
        // ponytail: roots fixos; descobrir os ~79 harnesses por convencao (~/.<x>/skills) e o proximo passo.
        // Ordem importa: o deposito canonico primeiro (dedupe por caminho real mantem o primeiro).
        let roots = [Root(tool: "agents", url: lock.skillsDir, required: true), Root(tool: "claude", url: home.appendingPathComponent(".claude/skills")),
                     Root(tool: "codex", url: home.appendingPathComponent(".codex/skills"))]
        let pluginBase = home.appendingPathComponent(".claude/plugins")
        let backup = Backup(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkillManager/backups"))
        struct Scan: Sendable { var scan: SkillScanner.Result; var lock: LockFile.Inspection; var backupError: String? }
        do {
            // Baseline do guard: erro de banco PROPAGA (nao desliga o guard em silencio).
            let prev = try await db.lastKnownLockCount()
            let s = await Task.detached(priority: .userInitiated) { () -> Scan in
                // Disco (plugins, scan, lock, backup) fora da main thread. Lock lido UMA vez: origem, hash, evidencia e contagem
                // saem dos mesmos bytes.
                let insp = lock.inspect(previousCount: prev)
                var backupError: String?
                if case .ok = insp.integrity {  // so faz backup de lock VALIDO
                    do { _ = try backup.dailyIfDue([lock.url]) } catch { backupError = "\(error)" }
                }
                return Scan(scan: SkillScanner.inspect(roots + SkillScanner.pluginRoots(under: pluginBase)), lock: insp, backupError: backupError)
            }.value
            guard gen == generation else { return }  // um rescan mais novo ja foi disparado: este resultado e velho
            if let e = s.backupError { try await db.log("error", "backup do lock falhou: \(e)") } // visivel no log, nao silencioso
            // Scan INCOMPLETO nao substitui o inventario. Lock suspeito NAO impede o scan: o inventario vem do disco e a
            // origem vem da ULTIMA EVIDENCIA BOA (lock_evidence); a evidencia so e escrita com lock integro.
            if !s.scan.unreadable.isEmpty {
                let paths = s.scan.unreadable.map(\.url.path)
                try await db.log("error", "scan abortado, roots ilegiveis: \(paths)"); status = "scan abortado (root ilegivel) — mostrando ultimo estado"; return
            }
            if case .ok = s.lock.integrity, let snap = s.lock.snapshot {
                try await db.ingest(s.scan.infos, origins: s.lock.origins, hashes: s.lock.hashes, lock: snap, exposures: s.scan.exposures)
                status = "\(s.scan.infos.count) skills"
            } else {
                let k = try await db.knownProvenance()
                try await db.ingest(s.scan.infos, origins: k.origins, hashes: k.hashes, exposures: s.scan.exposures)
                try await db.log("error", "lock suspeito: \(s.lock.integrity); origens vieram da evidencia")
                status = "LOCK SUSPEITO (\(s.lock.integrity)) — nao rode npx skills; origens da ultima evidencia boa"
            }
            rows = try await db.skills(limit: 5000)
        } catch { status = "erro: \(error)" }
    }
}

struct ContentView: View {
    @State var model = Model()
    var body: some View {
        NavigationSplitView {
            List(Palette.all) { p in Button(p.name) { model.palette = p } }.frame(minWidth: 160)
        } detail: {
            List(model.visible.indices, id: \.self) { i in
                let r = model.visible[i]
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
