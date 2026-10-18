import SwiftUI
import SkillCore

/// Interface NOVA, aba Atualizacoes: quais skills do lock tem versao mais nova no GitHub (`Outdated`, mesmo criterio do `skills update`).
/// So consulta quando o usuario pede (custa cota do GitHub). Resultado so em memoria: nada novo para sincronizar. Atualizar = o CLI,
/// pela folha de plano com aprovacao de sempre (`Model.updateSkills`).
struct NewUpdatesTab: View {
    @Bindable var model: Model
    @Environment(\.skin) private var skin
    @State private var result: [String: Outdated.Status] = [:]
    @State private var skipped: [String: String] = [:]
    @State private var repos = 0
    @State private var checking = false
    @State private var error: String?
    @State private var checkedAt: Date?
    @State private var lockHashes: [String: String] = [:]   // hash de cada skill no lock QUANDO a verificacao rodou

    private struct LockIntegrityRefused: Error { let integrity: String }
    private struct Row: Identifiable { let id: String; let status: Outdated.Status; var item: CatalogItem? }
    private var rows: [Row] {
        result.map { Row(id: $0.key, status: $0.value, item: item($0.key)) }.sorted { (rank($0.status), $0.id) < (rank($1.status), $1.id) }
    }
    private var outdatedItems: [CatalogItem] { rows.filter { if case .outdated = $0.status { true } else { false } }.compactMap(\.item) }
    private func item(_ name: String) -> CatalogItem? { Model.cliTargets(model.items).first { $0.dir == name } }
    private func rank(_ s: Outdated.Status) -> Int { switch s { case .outdated: 0; case .unknown: 1; case .current: 2 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compara o hash de cada skill no lock com a pasta dela no GitHub (o mesmo critério do `skills update`). Uma consulta por repositório, sem login: o GitHub permite 60 por hora para este computador inteiro. Nada é gravado; atualizar é pelo CLI, com a aprovação de sempre.")
                .font(.callout).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(checking ? "Verificando…" : "Verificar no GitHub") { Task { await check() } }.disabled(checking)
                if !outdatedItems.isEmpty {
                    // um comando so, para todas: o CLI nao roda dois ao mesmo tempo (mesmo lock)
                    Button("Atualizar todas as desatualizadas (\(outdatedItems.count))…") { model.updateSkills(outdatedItems) }
                        .buttonStyle(.borderedProminent).disabled(model.running)
                }
                if model.running { ProgressView().controlSize(.small); Text("executando o `skills`… os botões voltam quando terminar").font(.caption).foregroundStyle(skin.warn) }
                Spacer()
                if let checkedAt { Text("Verificado \(checkedAt.formatted(date: .omitted, time: .shortened)) · \(repos) repositório(s)").font(.caption).foregroundStyle(skin.muted) }
            }
            if let error { Label(error, systemImage: "xmark.octagon").foregroundStyle(skin.bad).textSelection(.enabled) }
            if !result.isEmpty {
                let n = rows.reduce(into: [0, 0, 0]) { $0[rank($1.status)] += 1 }
                Text("\(n[0]) desatualizada(s) · \(n[2]) em dia · \(n[1]) sem resposta · \(skipped.count) fora da verificação").font(.caption.weight(.medium))
            }
            List {
                ForEach(rows) { r in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        badge(r.status)
                        Text(r.id).font(.callout.weight(.medium))
                        Text(detail(r)).font(.caption).foregroundStyle(skin.muted).lineLimit(2).textSelection(.enabled)
                        Spacer()
                        if case .outdated = r.status, let i = r.item { Button("Atualizar…") { model.updateSkills([i]) }.controlSize(.small).disabled(model.running) }
                    }
                }
                if !skipped.isEmpty {
                    Section("Fora da verificação") {
                        ForEach(skipped.sorted { $0.key < $1.key }, id: \.key) { k, why in
                            HStack { Text(k).font(.callout); Text(why).font(.caption).foregroundStyle(skin.muted) }
                        }
                    }
                }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            .overlay { if result.isEmpty && !checking { ContentUnavailableView("Ainda não verificado", systemImage: "arrow.triangle.2.circlepath", description: Text("A verificação só roda quando você pede.")) } }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // `skills update` termina com rescan: reler o lock e recalcular SEM rede (a atualizada vira "em dia" na hora)
        .onChange(of: model.scansApplied) { _, _ in Task { await reconcile() } }
    }

    private func reconcile() async {
        guard !result.isEmpty, !checking else { return }
        let lock = LockFile.standard()
        let now = await Task.detached { lock.inspect() }.value
        guard case .ok = now.integrity else { error = "o lock mudou e não está íntegro (\(now.integrity)): verifique de novo"; return }
        result = Outdated.reconcile(result, before: lockHashes, after: now.hashes)
        lockHashes = lockHashes.reduce(into: [:]) { d, kv in if let h = now.hashes[kv.key] { d[kv.key] = h } }
    }

    private func badge(_ s: Outdated.Status) -> some View {
        let (t, c): (String, Color) = switch s { case .outdated: ("nova versão", skin.warn); case .unknown: ("sem resposta", skin.muted); case .current: ("em dia", skin.ok) }
        return Text(t).font(.caption.weight(.semibold)).foregroundStyle(c).frame(width: 90, alignment: .leading)
    }
    private func detail(_ r: Row) -> String {
        switch r.status {
        case .current: ""
        case .outdated(let remote): "GitHub: \(remote.prefix(10))…" + (r.item == nil ? " (não está no depósito global: atualize pelo CLI)" : "")
        case .unknown(let why): why
        }
    }

    private func check() async {
        checking = true; error = nil
        defer { checking = false }
        let lock = LockFile.standard()
        do {
            // disco fora da main thread; integridade antes (invariante 3): lock suspeito nao vira lista de "em dia"
            let read = try await Task.detached { () -> Result<([Outdated.Entry], [String: String]), LockIntegrityRefused> in
                let i = lock.integrity()
                guard case .ok = i else { return .failure(LockIntegrityRefused(integrity: "\(i)")) }
                return .success(Outdated.entries(try lock.entries()))
            }.value
            let (check, skip): ([Outdated.Entry], [String: String])
            switch read {
            case .success(let v): (check, skip) = v
            case .failure(let r): error = "O lock do npx skills não está íntegro (\(r.integrity)): nada foi consultado."; return
            }
            skipped = skip
            repos = Set(check.map(\.repo)).count
            lockHashes = Dictionary(check.map { ($0.name, $0.lockHash) }, uniquingKeysWith: { a, _ in a })
            result = await Outdated.check(check)
            checkedAt = Date()
            // um `skills update` que rodou DURANTE a consulta teve o reconcile pulado: confere agora contra o lock atual
            checking = false
            await reconcile()
            let n = result.values.filter { if case .outdated = $0 { true } else { false } }.count
            model.note("GitHub: \(n) skill(s) com versão nova de \(check.count) verificada(s)")
            await model.logSafely("info", "desatualizadas: \(n) de \(check.count) (\(repos) repositórios)")
            // Na mesma ida ao GitHub (pedida pelo usuario): prova o conteudo das que o hash do lock nao confere sozinho (skill na raiz
            // do repo = SHA de commit; repo com metadata.json). Cache eterno; a cota e dividida com a checagem acima (40 + 15 < 60/h).
            if let db = model.db {
                do {
                    let p = try await db.resolvePendingLockHashProofs(maxRequests: 15)
                    if p.proved + p.unprovable > 0 { model.note("conteúdo conferido no GitHub: \(p.proved) provada(s), \(p.unprovable) sem como provar") }
                    if !p.failed.isEmpty { model.note("não deu para conferir \(p.failed.count): \(p.failed.prefix(2).joined(separator: "; "))") }
                    if p.proved > 0 { await model.rescan() }
                } catch { model.note("conferência do conteúdo não gravada: \(error)") }
            }
        } catch { self.error = "lock ilegível: \(error)" }
    }
}
