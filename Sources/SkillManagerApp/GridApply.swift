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
            lastBatchClaudeOff = []; lastBatchCodexOff = []; lastBatchConfigOnly = false
            func pick(_ keys: Set<String>?) -> [CatalogItem] { (keys ?? []).compactMap { byKey[$0] } }
            let cOff = await applyConfigOff(pick(p.configOff["claude-code"]), family: "claude-code", off: true)
            let cOn = await applyConfigOff(pick(p.configOn["claude-code"]), family: "claude-code", off: false)
            let xOff = await applyConfigOff(pick(p.configOff["codex"]), family: "codex", off: true)
            let xOn = await applyConfigOff(pick(p.configOn["codex"]), family: "codex", off: false)
            let configChanged = cOff.items.count + cOn.items.count + xOff.items.count + xOn.items.count
            // so o que DE FATO desligou entra no desfazer (falha nao vira "religar" algo que ja estava desligado antes)
            lastBatchClaudeOff = Set(cOff.items.map(\.name)); lastBatchCodexOff = Set(xOff.items.map(\.key)); lastConfigBatch.codexFiles = xOff.codexFiles
            // sem atalhos nesta leva: o desfazer religa e NAO volta a leva anterior. Com atalhos: a proposta (keepsConfigBatch) vira a
            // leva e o desfazer volta os atalhos E religa esta config. Se a proposta for CANCELADA, o desfazer so religa a config.
            lastBatchConfigOnly = true   // ate a proposta ser APLICADA (applyProposal tira); cancelada = desfazer so religa a config
            // REMOVIDAS (segundo clique): o mesmo caminho de "Tirar de ferramentas" -- atalho sai; copia/pasta propria vai para o lixo do
            // app (diario + desfazer). Um lote so para todas as ferramentas: o "Desfazer ultimo" devolve tudo e religa a config acima.
            if !p.removals.isEmpty, let db {
                let include: Set<ToolRemovalPlan.Action> = [.removeLink, .removeBrokenLink, .trashCopy, .trashOwnFolder]
                let batch = UUID().uuidString
                var links = 0, trashed = 0, refused: [String] = []
                for (tool, dirs) in p.removals.sorted(by: { $0.key < $1.key }) {
                    do {
                        let rp = try await db.toolRemovalPlan(tool: tool, dirs: dirs)
                        refused += rp.entries(.cannot).map { "\($0.dir) → \(tool): \($0.detail)" }
                        let r = try await db.applyToolRemoval(rp, include: include, batch: batch)
                        links += r.linksRemoved; trashed += r.trashed; refused += r.refused
                        try await rememberRemoval(rp, include: include)
                    } catch { refused.append("\(tool): \(error)") }
                }
                if links + trashed > 0 { lastBatchConfigOnly = false }
                note("grade: \(links) atalho(s) removido(s), \(trashed) pasta(s) no lixo do app" + (refused.isEmpty ? "" : "; \(refused.count) recusada(s): \(refused.prefix(3).joined(separator: "; "))"))
                await logSafely("info", "grade removeu: \(links) atalhos, \(trashed) pastas" + (refused.isEmpty ? "" : "; recusas: \(refused.joined(separator: "; "))"))
                await rescan(); await refreshActions()
            }
            if !its.isEmpty {
                proposal = Proposal(kind: .removeMisplaced, items: its, plan: merged,
                                    customTitle: "Grade: atalhos em \(its.count) skill(s) — \(merged.steps.count) passo(s)", toolChanges: changes,
                                    keepsConfigBatch: true, configAlreadyChanged: configChanged)
            }
        }
    }
}

/// O que a ultima leva desligou na config: Claude por nome, Codex pelo caminho real. `configOnly` = a leva nao mexeu em atalhos.
struct ConfigBatch: Codable, Equatable {
    var claude: Set<String> = [], codex: Set<String> = [], configOnly = false
    /// SKILL.md exatos que a leva desligou no Codex: o desfazer religa SO esses (nil = lote antigo, gravado antes: todas as copias).
    var codexFiles: Set<String>? = nil
}

/// Executa as edicoes de config UMA de cada vez, fora da main thread (o corpo e sincrono: sem reentrada no meio de uma edicao).
actor ConfigWriter {
    func run(_ body: @Sendable () throws -> Void) throws { try body() }
}
