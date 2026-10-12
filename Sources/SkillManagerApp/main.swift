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
        let result = await Task.detached(priority: .userInitiated) { () -> ([SkillInfo], [String: String]) in
            // Descoberta de plugins percorre o disco: fica fora da main thread.
            let infos = Scanner.scan(roots + Scanner.pluginRoots(under: pluginBase))
            let origins = ((try? lock.entries()) ?? [:]).compactMapValues { $0["source"] as? String }
            return (infos, origins)
        }.value
        do {
            try await db.ingest(result.0, origins: result.1)
            rows = try await db.skills()
            status = "\(rows.count) skills"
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
