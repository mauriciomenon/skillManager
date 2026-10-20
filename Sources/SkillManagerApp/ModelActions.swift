import SwiftUI
import AppKit
import SkillCore

/// Model: acoes sobre links (plano, aprovacao, aplicacao), tirar de ferramentas e desfazer.
extension Model {
    // MARK: Acoes sobre links, levas, tirar de ferramentas e desfazer (movido de Model.swift; propriedades guardadas ficaram la)
    // MARK: Acoes sobre links (plano -> aprovacao -> aplicacao -> desfazer). Nada muda no disco antes de "Aplicar".
    struct Proposal: Identifiable {
        let id = UUID(); let kind: Suggestion.Kind; let items: [CatalogItem]; let plan: LinkPlan
        var customTitle: String? = nil   // planos que nao sao sugestao (ex.: ligar/desligar ferramentas)
        /// Ligar/desligar por ferramenta: ao aplicar, lembra onde o usuario TIROU (e esquece onde religou). Ver `tool_exclusion`.
        var toolChanges: [(dir: String, kind: SkillKind, add: Set<String>, remove: Set<String>)] = []
        /// Proposta da grade: a config desligada junto com ela entra no MESMO desfazer.
        var keepsConfigBatch = false
        /// Quantas skills a grade JA mudou na config antes desta proposta: cancelar nao volta isso (o Desfazer religa). A folha avisa.
        var configAlreadyChanged = 0
        /// Leva (id do diario) a usar ao aplicar: a da grade, que ja removeu atalhos nela; nil = leva nova.
        var batch: String? = nil
        var title: String {
            if let customTitle { return customTitle }
            if items.count == 1, let i = items.first {
                switch kind {
                case .removeMisplaced: return "Remover links de “\(i.name)” fora da regra"
                case .removeReappeared: return "Tirar “\(i.name)” de novo de \(i.reappearedTools.joined(separator: ", "))"
                case .repairLinks: return "Reapontar links quebrados de “\(i.name)” à pasta global"
                case .removeDeadLinks: return "Remover links quebrados de “\(i.name)”"
                case .restoreVerified: return "Restaurar “\(i.name)”"
                }
            }
            return Suggestion(kind: kind, items: items).title
        }
    }

    /// Plano de links para 1 ou N itens (sugestao automatica ou selecao em massa). Nada muda antes de "Aplicar".
    func propose(_ kind: Suggestion.Kind, items: [CatalogItem]) {
        guard let db, !items.isEmpty else { return }
        if kind == .restoreVerified { confirmingRestore = ItemGroup(items: items); return }
        Task {
            do { proposal = Proposal(kind: kind, items: items, plan: try await db.bulkPlan(kind, items: items)) }
            catch { status = "não foi possível planejar: \(error)" }
        }
    }

    /// Ligar/desligar a skill em ferramentas: vira um plano de atalhos que o usuario revisa e aplica (com desfazer) na folha de sempre.
    func proposeToolLinks(_ item: CatalogItem, add: Set<String>, remove: Set<String>) {
        guard let db, !(add.isEmpty && remove.isEmpty) else { return }
        editingTools = nil
        Task {
            do {
                let plan = try await db.planToolLinks(item, add: add, remove: remove)
                proposal = Proposal(kind: .removeMisplaced, items: [item], plan: plan, customTitle: "Ferramentas de “\(item.name)”: ligar \(add.count), desligar \(remove.count)",
                                    toolChanges: [(item.dir, item.kind, add, remove)])
            } catch { status = "não foi possível planejar: \(error)" }
        }
    }

    /// Liga/desliga favorita (vale para 1 ou para a selecao inteira) e atualiza a lista na hora.
    func toggleFavorite(_ targets: [CatalogItem]) {
        guard let db, !targets.isEmpty else { return }
        let on = !targets.allSatisfy(\.favorite)
        Task {
            do {
                for t in targets { try await db.setFavorite(t.dir, kind: t.kind, on) }
                try await reloadCatalog()
            } catch { status = "favorita não salva: \(error)" }
        }
    }

    /// Protege/libera (por nome de pasta). Protegida: nenhuma acao a tira de ferramenta nem a desinstala.
    func setProtected(_ targets: [CatalogItem], _ on: Bool) {
        guard let db, !targets.isEmpty else { return }
        Task {
            do {
                for d in Set(targets.map(\.dir)) { try await db.setProtected(d, on) }
                try await reloadCatalog()
                status = "\(targets.count) skill(s) \(on ? "protegida(s)" : "liberada(s)")"
            } catch { status = "proteção não salva: \(error)" }
        }
    }

    // MARK: Visoes salvas (filtro da lateral + filtros + busca + agrupamento)
    func saveCurrentView(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let db, !name.isEmpty else { return }
        let v = SavedView(name: name, filter: filter, criteria: criteria, query: query, grouping: grouping)
        Task {
            do { savedViews = try await db.saveView(v); status = "visão “\(name)” salva" } catch { status = "visão não salva: \(error)" }
        }
    }
    func applyView(_ name: String) {
        guard let v = savedViews.first(where: { $0.name == name }) else { return }
        sidebar = .filter(v.filter); criteria = v.criteria; query = v.query; grouping = v.grouping
    }
    func deleteView(_ name: String) {
        guard let db else { return }
        Task { do { savedViews = try await db.deleteView(name) } catch { status = "visão não apagada: \(error)" } }
    }

    func restoreVerified(_ items: [CatalogItem]) {
        guard let db else { return }
        confirmingRestore = nil
        lastConfigBatch = ConfigBatch()
        Task {
            do {
                let r = try await db.restoreVerified(items)
                status = "\(r.restored.count) restaurada(s)" + (r.refused.isEmpty ? "" : ", \(r.refused.count) recusada(s)")
                await rescanAfterAction()
            } catch { status = "erro ao restaurar: \(error)" }
        }
    }

    func applyProposal(_ p: Proposal) {
        guard let db, proposal?.id == p.id else { return }
        // Leva nova: o desfazer passa a ser desta. Vinda da GRADE: a config que a grade acabou de desligar e da MESMA acao,
        // entao o desfazer volta os atalhos E religa a config (antes so os atalhos).
        if !p.keepsConfigBatch { lastConfigBatch = ConfigBatch() }
        proposal = nil
        Task {
            do {
                let r = try await db.applyLinks(p.plan, batch: p.batch)
                // so vira "leva com atalhos" se ALGUM atalho mudou; tudo recusado = o desfazer continua so na config (nao volta a
                // leva de atalhos ANTERIOR)
                if p.keepsConfigBatch && !r.applied.isEmpty { lastBatchConfigOnly = false }
                status = "\(r.applied.count) link(s) alterado(s)" + (r.refused.isEmpty ? "" : ", \(r.refused.count) recusado(s)")
                await rescan()
                for c in p.toolChanges {
                    // "tirada" so onde o disco confirma que saiu: recusa (protegida, atalho compartilhado) nao vira exclusao falsa
                    try await db.setExcluded(c.dir, kind: c.kind, tools: c.remove.subtracting(toolsSeeing(c.dir, c.kind)), true)
                    // idem para religar: so esquece a retirada onde o atalho de fato voltou (Recolocar recusado nao apaga a decisao)
                    try await db.setExcluded(c.dir, kind: c.kind, tools: c.add.intersection(toolsSeeing(c.dir, c.kind)), false)
                }
                if !p.toolChanges.isEmpty { try await reloadCatalog() }
                await refreshActions()
            } catch { status = "erro ao aplicar: \(error)" }
        }
    }

    func undoLast() {
        guard let db, !undoing else { return }
        undoing = true
        let b = lastConfigBatch, configOnly = b.configOnly, codexFiles = b.codexFiles
        lastConfigBatch = ConfigBatch()
        Task {
            defer { undoing = false }
            do {
                if configOnly { status = "desfeito: só a config (a última ação não mexeu em atalhos)" }   // NAO voltar a leva de atalhos ANTERIOR
                else {
                    let r = try await db.undoLastBatch()
                    status = "desfeito: \(r.links) atalho(s)" + (r.trash > 0 ? ", \(r.trash) pasta(s) voltaram do lixo" : "") + (r.refused == 0 ? "" : ", \(r.refused) recusado(s): " + r.why.prefix(2).joined(separator: "; ") + (r.refused > 2 ? "…" : ""))
                    await rescanAfterAction()
                }
            } catch {
                status = "erro ao desfazer: \(error)"
                lastConfigBatch = b   // nada desfeito: o lote volta
                return
            }
            let c = await applyConfigOff(items.filter { b.claude.contains($0.name) }, family: "claude-code", off: false)
            // so os SKILL.md que a leva desligou: uma copia que ja estava desligada antes continua desligada
            let x = await applyConfigOff(items.filter { b.codex.contains($0.key) }, family: "codex", off: false, onlyCodexFiles: codexFiles)
            // o que NAO religou continua no lote (o "Desfazer ultimo" pode tentar de novo); o resto saiu
            var left = ConfigBatch(claude: b.claude.subtracting(c.items.map(\.name)), codex: b.codex.subtracting(x.items.map(\.key)), configOnly: true, codexFiles: codexFiles)
            for (fam, keys) in (b.json ?? [:]).sorted(by: { $0.key < $1.key }) {
                let r = await applyConfigOff(items.filter { keys.contains($0.key) }, family: fam, off: false)
                let rest = keys.subtracting(r.items.map(\.key))
                if !rest.isEmpty { left.json = (left.json ?? [:]).merging([fam: rest]) { $1 } }
            }
            // desligadas na config de um PROJETO: religa no mesmo projeto
            for (proj, fams) in (b.projects ?? [:]).sorted(by: { $0.key < $1.key }) {
                for (fam, keys) in fams.sorted(by: { $0.key < $1.key }) {
                    let r = await applyConfigOff(items.filter { keys.contains($0.key) }, family: fam, off: false, project: proj)
                    let rest = keys.subtracting(r.items.map(\.key))
                    if !rest.isEmpty { var p = left.projects ?? [:]; p[proj, default: [:]][fam] = rest; left.projects = p }
                }
            }
            // o que a leva RELIGOU (ex.: grade removeu uma celula desligada) volta a ficar desligado
            for (fam, keys) in (b.reenabled ?? [:]).sorted(by: { $0.key < $1.key }) {
                let r = await applyConfigOff(items.filter { keys.contains($0.key) }, family: fam, off: true)
                let rest = keys.subtracting(r.items.map(\.key))
                if !rest.isEmpty { left.reenabled = (left.reenabled ?? [:]).merging([fam: rest]) { $1 } }
            }
            if !left.isEmpty {
                lastConfigBatch = left
                note("\(left.count) skill(s) não religaram: use “Desfazer último” de novo")
            }
        }
    }
    /// Botao "Desfazer ultimo": ha leva de atalhos/Lixeira OU config desligada pela ultima acao (`lastConfigBatch`, gravado no banco).
    var canUndoAny: Bool { !undoing && (canUndo || !lastConfigBatch.isEmpty) }

    /// Ferramentas que AINDA enxergam a skill (depois do rescan).
    func toolsSeeing(_ dir: String, _ kind: SkillKind) -> Set<String> {
        Set(items.filter { $0.dir == dir && $0.kind == kind }.flatMap(\.harnesses))
    }

    // MARK: Tirar skills de UMA ferramenta (atalho some; copia vai para a Lixeira; pasta propria so se marcada)
    func loadToolPlan(_ tool: String) async {
        guard let db else { return }
        do { toolPlans[tool] = try await db.toolRemovalPlan(tool: tool) } catch { status = "\(tool): não foi possível planejar: \(error)" }
        await loadConfigRefs()
    }

    // MARK: Tirar a selecao de VARIAS ferramentas numa acao (uma leva: um desfazer volta tudo)
    /// Plano por ferramenta, so das pastas selecionadas. Somente leitura.
    func multiToolPlans(_ items: [CatalogItem], tools: [String]) async -> [ToolRemovalPlan] {
        guard let db else { return [] }
        let dirs = Set(items.map(\.dir))
        var out: [ToolRemovalPlan] = []
        for t in tools {
            do { out.append(try await db.toolRemovalPlan(tool: t, dirs: dirs)) } catch { status = "\(t): não foi possível planejar: \(error)" }
        }
        return out
    }
    /// Aplica todos os planos na MESMA leva; o que nao sai por atalho (le a pasta global direto) e desligado na config da ferramenta.
    /// `configOff`: familia de config -> chaves dos itens.
    func applyMultiToolRemoval(_ plans: [ToolRemovalPlan], include: Set<ToolRemovalPlan.Action>, configOff: [String: Set<String>]) {
        guard let db else { return }
        multiRemoval = nil
        let batch = UUID().uuidString
        Task {
            var links = 0, trashed = 0, refused = 0, errors: [String] = []
            for p in plans {
                do {
                    let r = try await db.applyToolRemoval(p, include: include, batch: batch)
                    links += r.linksRemoved; trashed += r.trashed; refused += r.refused.count
                } catch { errors.append("\(p.tool): erro ao remover: \(error)"); refused += 1 }
            }
            await rescan()
            for p in plans {
                do { try await rememberRemoval(p, include: include) } catch { errors.append("\(p.tool): não registrado: \(error)") }
            }
            do { try await reloadCatalog() } catch { errors.append("lista não recarregada: \(error)") }
            await refreshActions()
            status = "\(plans.count) ferramenta(s): \(links) atalho(s) removido(s), \(trashed) pasta(s) no lixo do app" + (refused == 0 ? "" : ", \(refused) recusado(s)")
                + (errors.isEmpty ? "" : " — " + errors.joined(separator: "; "))
            if !errors.isEmpty { await logSafely("error", "tirar de ferramentas: " + errors.joined(separator: "; ")) }
            // config em SEQUENCIA e so o que de fato mudou entra no desfazer
            var b = ConfigBatch(configOnly: links + trashed == 0)   // sem atalho/pasta nesta leva: o desfazer NAO pode voltar a leva anterior
            for fam in Model.configFamilies {
                guard let keys = configOff[fam] else { continue }
                b.record(fam, await applyConfigOff(items.filter { keys.contains($0.key) }, family: fam, off: true))
            }
            lastConfigBatch = b
        }
    }

    func applyToolRemoval(_ plan: ToolRemovalPlan, include: Set<ToolRemovalPlan.Action>) {
        guard let db else { return }
        removingFromTool = nil
        Task {
            do {
                let r = try await db.applyToolRemoval(plan, include: include)
                lastConfigBatch = ConfigBatch()          // leva nova: o desfazer nao religa nada no Claude
                status = "\(plan.tool): \(r.linksRemoved) atalho(s) removido(s), \(r.trashed) pasta(s) no lixo do app" + (r.refused.isEmpty ? "" : ", \(r.refused.count) recusado(s)")
                await rescan()
                try await rememberRemoval(plan, include: include)
                try await reloadCatalog()
                await refreshActions(); await loadToolPlan(plan.tool)
            } catch { status = "erro ao remover: \(error)" }
        }
    }

}
