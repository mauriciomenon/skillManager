import SwiftUI
import SkillCore

/// STATUS 9: aprovar a troca de copias identicas por atalhos para a pasta global. Mostra cada copia e quem a le; aplicar revalida no disco.
struct CopyToLinkSheet: View {
    let model: Model
    let plan: CopyToLinkPlan
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Trocar \(plan.entries.count) cópia(s) idêntica(s) por atalho").font(.title3.weight(.semibold))
            Text("Cada pasta abaixo é uma cópia real, idêntica à da pasta global (~/.agents/skills). Ela vai para o lixo do app (Application Support/SkillManager/trash, com diário) e, no lugar, fica um atalho para a pasta global: a ferramenta continua vendo a mesma skill, e a próxima atualização passa a valer para ela também. Antes de mover, o app confere de novo se a cópia ainda é idêntica; se mudou, ela fica. “Desfazer último” devolve as pastas.")
                .font(.callout).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            List(plan.entries) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.dir).font(.callout.weight(.medium))
                    Text(e.path).font(.caption.monospaced()).foregroundStyle(skin.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Text("lida por: \(e.tools.joined(separator: ", "))").font(.caption).foregroundStyle(skin.muted)
                }
            }
            .frame(minHeight: 200, maxHeight: 360)
            HStack {
                Text("Cópias de projeto e de plugin não entram (são escolha sua / do plugin).").font(.caption).foregroundStyle(skin.muted)
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Trocar por atalho") { model.applyCopyToLink(plan); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 720).modifier(Themed(skin: skin))
    }
}

extension Model {
    struct CopyToLinkBox: Identifiable { let id = UUID(); let plan: CopyToLinkPlan }

    /// `items` nil = todas as copias identicas globais; senao so as dessas skills.
    func openCopyToLink(_ items: [CatalogItem]?) {
        guard let db else { return }
        let dirs = items.map { Set($0.filter { $0.kind == .pure }.map(\.dir)) }
        Task {
            do {
                let p = try await db.copyToLinkPlan(dirs: dirs)
                if p.entries.isEmpty { note("nenhuma cópia idêntica fora da pasta global para trocar por atalho"); return }
                copyToLink = CopyToLinkBox(plan: p)
            } catch { note("não foi possível planejar a troca: \(error)") }
        }
    }

    /// STATUS 10: plano de ligar/tirar `item` num projeto aprovado, na folha de aprovacao de atalhos de sempre (com desfazer).
    func proposeProjectLinks(_ item: CatalogItem, project: String, add: Bool) {
        guard let db else { return }
        Task {
            do {
                let p = try await db.projectLinkPlan(dir: item.dir, project: project, add: add, restrictedTo: item.restrictedTo)
                let name = URL(fileURLWithPath: project).lastPathComponent
                if p.steps.isEmpty {
                    note("nada a \(add ? "ligar" : "tirar") em \(name)" + (p.refused.isEmpty ? (add ? " (o projeto não tem pasta de skills de nenhuma ferramenta)" : "") : ": " + p.refused.prefix(3).map { "\(URL(fileURLWithPath: $0.path).lastPathComponent): \($0.why.explanation)" }.joined(separator: "; ")))
                    return
                }
                proposal = Proposal(kind: .removeMisplaced, items: [item], plan: p,
                                    customTitle: "\(add ? "Ligar" : "Tirar") “\(item.name)” \(add ? "no" : "do") projeto \(name) — \(p.steps.count) atalho(s)")
            } catch { note("projeto: \(error)") }
        }
    }

    func applyCopyToLink(_ plan: CopyToLinkPlan) {
        guard let db else { return }
        copyToLink = nil
        Task {
            do {
                let r = try await db.applyCopyToLink(plan, codexOffDirs: ToolConfig.codexOffDirs(configRefs))
                lastBatchClaudeOff = []; lastBatchCodexOff = []; lastBatchConfigOnly = false   // leva nova de atalhos/Lixeira: o desfazer volta ela
                note("\(r.converted) cópia(s) trocada(s) por atalho (pastas no lixo do app)" + (r.refused.isEmpty ? "" : "; \(r.refused.count) recusada(s): \(r.refused.prefix(3).joined(separator: "; "))"))
                await logSafely("info", "copia->atalho: \(r.converted) feitas, \(r.refused.count) recusadas")
                await rescan(); await refreshActions()
            } catch { note("troca por atalho parou: \(error)") }
        }
    }
}
