import SwiftUI
import SkillCore

/// Aplicar a grade skill x ferramenta (a tela fica em GridWindow.swift).
extension Model {
    /// Ferramentas cuja pasta global E a pasta global de skills (ou um atalho para ela): nao ha atalho por skill a criar/remover.
    func directTools() async -> Set<String> {
        await Task.detached {
            let lock = LockFile.standard()
            let depot = lock.skillsDir.resolvingSymlinksInPath().path
            return Set(StandardRoots.all(lock: lock).filter { $0.scope == "global" && $0.tool != "agents" && $0.url.resolvingSymlinksInPath().path == depot }.map(\.tool))
        }.value
    }

    /// Pasta global de cada ferramenta (com ~), so para a grade explicar a coluna.
    func toolFolders() async -> [String: String] {
        await Task.detached {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return Dictionary(StandardRoots.all(lock: .standard()).filter { $0.scope == "global" }.map { r in
                (r.tool, r.url.path.hasPrefix(home + "/") ? "~" + r.url.path.dropFirst(home.count) : r.url.path)
            }, uniquingKeysWith: { a, _ in a })
        }.value
    }

    /// Ordem: 1) PLANEJA os atalhos (so leitura) -- se falhar, nada e gravado; 2) config, uma edicao por vez, cada falha dita
    /// (as que deram certo continuam valendo e o "Desfazer ultimo" sabe religar); 3) abre UMA proposta de atalhos.
    func applyGrid(_ p: ToolGrid.Plan) {
        let byKey = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        Task {
            var merged = LinkPlan(), changes: [(dir: String, kind: SkillKind, add: Set<String>, remove: Set<String>)] = [], its: [CatalogItem] = []
            if !p.links.isEmpty, let db {
                do {
                    for (key, add) in p.links.sorted(by: { $0.key < $1.key }) {
                        guard let i = byKey[key] else { continue }
                        let lp = try await db.planToolLinks(i, add: add, remove: [])
                        merged.steps += lp.steps; merged.refused += lp.refused
                        changes.append((i.dir, i.kind, add, [])); its.append(i)
                    }
                } catch { note("grade não aplicada (nada mudou): não foi possível planejar os atalhos: \(error)"); return }
            }
            lastConfigBatch = ConfigBatch()
            func pick(_ keys: Set<String>?) -> [CatalogItem] { (keys ?? []).compactMap { byKey[$0] } }
            var configChanged = 0, batch = ConfigBatch()
            for fam in Set(p.configOff.keys).union(p.configOn.keys).sorted() {
                let off = await applyConfigOff(pick(p.configOff[fam]), family: fam, off: true)
                let on = await applyConfigOff(pick(p.configOn[fam]), family: fam, off: false)
                configChanged += off.items.count + on.items.count
                batch.record(fam, off)   // so o que DE FATO desligou entra no desfazer (falha nao vira "religar" algo ja desligado antes)
                if !on.items.isEmpty { batch.reenabled = (batch.reenabled ?? [:]).merging([fam: Set(on.items.map(\.key))]) { $0.union($1) } }
            }
            lastConfigBatch = batch
            // sem atalhos nesta leva: o desfazer religa e NAO volta a leva anterior. Com atalhos: a proposta (keepsConfigBatch) vira a
            // leva e o desfazer volta os atalhos E religa esta config. Se a proposta for CANCELADA, o desfazer so religa a config.
            lastBatchConfigOnly = true   // ate a proposta ser APLICADA (applyProposal tira); cancelada = desfazer so religa a config
            // REMOVIDAS (segundo clique): o mesmo caminho de "Tirar de ferramentas" -- atalho sai; copia/pasta propria vai para o lixo do
            // app (diario + desfazer). Um lote so para todas as ferramentas E para os atalhos novos da proposta abaixo: o "Desfazer
            // ultimo" devolve tudo (removidos e criados) e religa a config acima.
            let linkBatch = UUID().uuidString
            if !p.removals.isEmpty, let db {
                let include: Set<ToolRemovalPlan.Action> = [.removeLink, .removeBrokenLink, .trashCopy, .trashOwnFolder]
                var links = 0, trashed = 0, refused: [String] = [], done: [ToolRemovalPlan] = []
                for (tool, dirs) in p.removals.sorted(by: { $0.key < $1.key }) {
                    do {
                        let rp = try await db.toolRemovalPlan(tool: tool, dirs: dirs)
                        refused += rp.entries(.cannot).map { "\($0.dir) → \(tool): \($0.detail)" }
                        let r = try await db.applyToolRemoval(rp, include: include, batch: linkBatch)
                        links += r.linksRemoved; trashed += r.trashed; refused += r.refused
                        done.append(rp)
                    } catch { refused.append("\(tool): \(error)") }
                }
                if links + trashed > 0 { lastBatchConfigOnly = false }
                note("grade: \(links) atalho(s) removido(s), \(trashed) pasta(s) no lixo do app" + (refused.isEmpty ? "" : "; \(refused.count) recusada(s): \(refused.prefix(3).joined(separator: "; "))"))
                await logSafely("info", "grade removeu: \(links) atalhos, \(trashed) pastas" + (refused.isEmpty ? "" : "; recusas: \(refused.joined(separator: "; "))"))
                await rescan(); await refreshActions()
                // DEPOIS do rescan (so marca onde a ferramenta de fato deixou de ver a skill)
                for rp in done { do { try await rememberRemoval(rp, include: include) } catch { note("\(rp.tool): tirada não registrada: \(error)") } }
            }
            if !its.isEmpty {
                proposal = Proposal(kind: .removeMisplaced, items: its, plan: merged,
                                    customTitle: "Grade: atalhos em \(its.count) skill(s) — \(merged.steps.count) passo(s)", toolChanges: changes,
                                    keepsConfigBatch: true, configAlreadyChanged: configChanged, batch: linkBatch)
            }
        }
    }
}

/// O que a ultima leva desligou na config: Claude por nome, Codex pelo caminho real. `configOnly` = a leva nao mexeu em atalhos.
struct ConfigBatch: Codable, Equatable {
    var claude: Set<String> = [], codex: Set<String> = [], configOnly = false
    /// SKILL.md exatos que a leva desligou no Codex: o desfazer religa SO esses (nil = lote antigo, gravado antes: todas as copias).
    var codexFiles: Set<String>? = nil
    /// Familias JSON (`ToolConfig.jsonFamilies`) -> chaves dos itens desligados. Opcional: lote gravado antes ainda decodifica.
    var json: [String: Set<String>]? = nil

    /// Familia -> chaves que a leva RELIGOU (ex.: remover uma celula "desligada" limpa a linha da config): o desfazer desliga de novo.
    var reenabled: [String: Set<String>]? = nil
    /// Raiz do projeto -> familia JSON -> chaves desligadas na config DESSE projeto. Opcional: lote antigo ainda decodifica.
    var projects: [String: [String: Set<String>]]? = nil

    var count: Int {
        claude.count + codex.count + (json ?? [:]).values.reduce(0) { $0 + $1.count } + (reenabled ?? [:]).values.reduce(0) { $0 + $1.count }
            + (projects ?? [:]).values.flatMap(\.values).reduce(0) { $0 + $1.count }
    }
    var isEmpty: Bool { count == 0 }
    /// Acrescenta o que `applyConfigOff(off: true)` DE FATO desligou nesta familia (`project`: na config desse projeto).
    mutating func record(_ family: String, _ r: Model.ConfigOffResult, project: String? = nil) {
        guard !r.items.isEmpty else { return }
        if let project { var p = projects ?? [:]; p[project, default: [:]][family, default: []].formUnion(r.items.map(\.key)); projects = p; return }
        switch family {
        case "claude-code": claude.formUnion(r.items.map(\.name))
        case "codex": codex.formUnion(r.items.map(\.key)); codexFiles = (codexFiles ?? []).union(r.codexFiles)
        default: var j = json ?? [:]; j[family, default: []].formUnion(r.items.map(\.key)); json = j
        }
    }
}

/// Executa as edicoes de config UMA de cada vez, fora da main thread (o corpo e sincrono: sem reentrada no meio de uma edicao).
actor ConfigWriter {
    @discardableResult func run<T: Sendable>(_ body: @Sendable () throws -> T) throws -> T { try body() }
}
