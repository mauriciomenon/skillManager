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

    /// Decisao que so o usuario pode tomar (nunca automatica): o app mostra o motivo e pede confirmacao.
    /// A aprovacao fica presa ao NUMERO que o usuario viu: se o disco mudou e o resultado e outro, o app pergunta de novo.
    enum Pending: Equatable, Sendable {
        case acceptLockBaseline(count: Int)             // lock encolheu >50% (ou esvaziou): foi de proposito?
        case acceptInventoryShrink(from: Int, to: Int)  // inventario cairia >50%: foi de proposito?
        var message: String {
            switch self {
            case .acceptLockBaseline(let n): "O lock do npx skills agora tem \(n) entradas (antes tinha bem mais). Aceitar como novo normal?"
            case .acceptInventoryShrink(let a, let b): "O inventario cairia de \(a) para \(b) skills. Aceitar a reducao?"
            }
        }
    }
    var pending: Pending?

    /// Confirmado pelo usuario, para a decisao EXATA que o dialogo mostrou (`p`); se `pending` mudou desde entao, nada acontece.
    func accept(_ p: Pending) async {
        guard let db, pending == p else { return }
        pending = nil
        do {
            switch p {
            case .acceptLockBaseline(let n): try await db.acceptLockBaseline(count: n); await rescan()
            case .acceptInventoryShrink(_, let to): await rescan(shrinkApprovedTo: to)
            }
            try? await db.log("info", "usuario aceitou: \(p)")
        } catch { status = "erro: \(error)" }
    }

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

    func rescan(shrinkApprovedTo: Int? = nil) async {
        guard let db else { return }
        generation += 1   // `pending` so e limpo quando chega um NOVO veredito (um scan abortado nao faz a decisao sumir)
        let gen = generation
        status = "escaneando..."
        let lock = LockFile.standard()
        let backup = Backup(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkillManager/backups"))
        struct Scan: Sendable { var scan: SkillScanner.Result; var lock: LockFile.Inspection; var backupError: String? }
        do {
            // Baseline do guard e roots aprovados: erro de banco PROPAGA (nao desliga o guard em silencio).
            let prev = try await db.lastKnownLockCount()
            let approved = try await db.approvedRoots()
            let s = await Task.detached(priority: .userInitiated) { () -> Scan in
                // Disco (catalogo, plugins, scan, hash, lock, backup) fora da main thread. Lock lido UMA vez: origem, hash,
                // evidencia e contagem saem dos mesmos bytes.
                let insp = lock.inspect(previousCount: prev)
                var backupError: String?
                if case .ok = insp.integrity {  // so faz backup de lock VALIDO
                    do { _ = try backup.dailyIfDue([lock.url], validate: LockFile.isValidLock) } catch { backupError = "\(error)" }
                }
                return Scan(scan: SkillScanner.inspect(StandardRoots.all(lock: lock, approved: approved)), lock: insp, backupError: backupError)
            }.value
            guard gen == generation else { return }  // um rescan mais novo ja foi disparado: este resultado e velho
            if let e = s.backupError { try await db.log("error", "backup do lock falhou: \(e)") } // visivel no log, nao silencioso
            // A sequencia decisiva (abortar em root ilegivel; so lock .ok escreve evidencia; lock suspeito usa a ultima evidencia)
            // vive em `Database.applyScan` (core, testada). Aqui so se traduz o resultado em texto.
            let outcome = try await db.applyScan(s.scan, lock: s.lock, shrinkApprovedTo: shrinkApprovedTo)
            // Decisoes do usuario (compat, temas, aprovacoes, evidencia) em JSON, 1x por dia, depois de aplicar o scan. Falha fica no log.
            do { try await db.backupStateIfDue(to: Backup(root: StateBackup.backupRoot, keep: 30), file: StateBackup.stateFile) }
            catch { try? await db.log("error", "backup do estado falhou: \(error)") }
            let fresh = try await db.skills(limit: 5000)
            guard gen == generation else { return }  // revalida depois dos awaits: nao publicar estado/pendencia de um scan velho
            switch outcome {
            case .applied(let n):
                status = "\(n) skills" + (s.backupError.map { " — BACKUP DO LOCK FALHOU: \($0)" } ?? "")  // sem tela de log ainda: nao esconder
                pending = nil
            case .suspectLock(let why, _):
                status = Self.lockAdvice(why)
                if case .shrunk(_, let to) = why { pending = .acceptLockBaseline(count: to) } else { pending = nil }
            case .aborted: status = "scan abortado (root ilegivel) — mostrando ultimo estado"; return
            }
            rows = fresh
        } catch let refused as ScanRefused {
            try? await db.log("error", "scan recusado: \(refused)")
            guard gen == generation else { return }
            switch refused {
            case .empty: status = "scan vazio recusado (deposito vazio ou desmontado?) — mostrando ultimo estado"
            case .shrink(let a, let b): status = "inventario cairia de \(a) para \(b) — mostrando ultimo estado"; pending = .acceptInventoryShrink(from: a, to: b)
            }
        } catch {
            try? await db.log("error", "rescan falhou: \(error)")
            guard gen == generation else { return }
            status = "scan nao aplicado: \(error) — mostrando ultimo estado"
        }
    }

    /// Conselho por tipo de problema: "nao rode npx skills" so faz sentido quando rodar PIORA (lock existe mas e suspeito).
    static func lockAdvice(_ i: LockFile.Integrity) -> String {
        switch i {
        case .missing: "lock do npx skills AUSENTE — o proximo `npx skills add` cria um novo; origens vieram da ultima evidencia"
        case .unreadable: "lock sem permissao de leitura — corrija a permissao antes de rodar npx skills"
        case .oldVersion(let v): "lock em formato antigo (v\(v)): o npx skills vai zera-lo — faca backup antes"
        case .newerVersion(let v): "lock em formato mais novo (v\(v)) que este app entende — atualize o app"
        case .invalid: "LOCK SUSPEITO (corrompido/invalido) — nao rode npx skills; origens da ultima evidencia boa"
        case .shrunk(let a, let b): "lock encolheu de \(a) para \(b) entradas — nao rode npx skills ate revisar"
        case .ok: ""
        }
    }
}

struct ContentView: View {
    @State var model = Model()
    @State private var confirming = false
    var body: some View {
        NavigationSplitView {
            List(Palette.all) { p in Button(p.name) { model.palette = p } }.frame(minWidth: 160)
        } detail: {
            List(model.visible.indices, id: \.self) { i in
                let r = model.visible[i]
                HStack {
                    Text(r["name"]?.string ?? "?")
                    Spacer()
                    // Origem herdada por nome de pasta NAO e fato do lock; verificacao local x lock e outro sinal. Mostrar os dois.
                    let inherited = r["origin_inherited"]?.int == 1
                    Text((r["origin"]?.string ?? "local") + (inherited ? " (herdada)" : "")).foregroundStyle(.secondary)
                    if r["verified"]?.int == 1 { Image(systemName: "checkmark.seal") }
                    Text(r["health"]?.string ?? "")
                }
            }
            .searchable(text: $model.query)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Text(model.status).font(.caption)
                    if model.pending != nil { Button("Revisar…") { confirming = true }.font(.caption) }
                }.padding(4)
            }
        }
        .confirmationDialog(model.pending?.message ?? "", isPresented: $confirming, titleVisibility: .visible, presenting: model.pending) { p in
            Button("Aceitar", role: .destructive) { Task { await model.accept(p) } }
            Button("Cancelar", role: .cancel) {}
        }
        .task { await model.start() }
    }
}

@main struct SkillManagerApp: App {
    var body: some Scene { WindowGroup("Skill Manager") { ContentView() } }
}
