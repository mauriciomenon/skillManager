import SwiftUI
import SkillCore

/// Mudancas feitas FORA do app (a mao, outro app, acidente) e versoes diferentes da mesma skill. O app avisa com discricao; quem
/// decide e o usuario (19/10).
extension Model {
    /// "Lembrar como retirada" (vale para o "Tirar de novo" se o `skills update` recolocar) ou "Dispensar" o aviso.
    func resolveGone(_ g: [GoneExposure], remember: Bool) {
        guard let db, !g.isEmpty else { return }
        Task {
            do {
                try await db.resolveGone(g, remember: remember)
                note(remember ? "\(g.count) retirada(s) lembrada(s): se voltarem, o app propõe tirar de novo" : "\(g.count) aviso(s) dispensado(s)")
                try await reloadCatalog()
                await refreshActions()
            } catch { note("decisão não gravada: \(error)") }
        }
    }
    /// "Recolocar": atalho da pasta global de volta na ferramenta, revisado na folha de sempre (aplicar, desfazer).
    func proposeReplaceGone(_ g: [GoneExposure]) {
        guard let db, !g.isEmpty else { return }
        Task {
            do {
                let r = try await db.planReplaceGone(g)
                let changes = g.map { (dir: $0.dir, kind: $0.kind, add: Set([$0.tool]), remove: Set<String>()) }
                proposal = Proposal(kind: .removeMisplaced, items: r.items, plan: r.plan,
                                    customTitle: g.count == 1 ? "Recolocar “\(g[0].dir)” em \(Model.toolName(g[0].tool))" : "Recolocar \(g.count) skills nas ferramentas",
                                    toolChanges: changes)
            } catch { note("não foi possível planejar: \(error)") }
        }
    }
    static func toolName(_ id: String) -> String { Harnesses.everything.first { $0.id == id }?.name ?? id }
}

/// Cartao do painel de problemas: skills que sairam de uma ferramenta desde o ultimo scan.
struct GoneCard: View {
    let model: Model
    @Environment(\.skin) private var skin

    var body: some View {
        let g = model.gone
        if !g.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Label("Saíram de ferramentas desde o último scan · \(g.count)", systemImage: "rectangle.portrait.and.arrow.right").font(.callout.weight(.semibold))
                Text("Apagadas fora do app: por você, por outro app ou por acidente. Foi engano: recoloque (atalho da pasta global, com desfazer). Foi de propósito: lembre como retirada, e se o `skills update` recolocar, o app propõe tirar de novo.")
                    .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(g.prefix(8)) { x in
                    HStack(spacing: 6) {
                        Text("\(x.dir) · \(Model.toolName(x.tool))").font(.caption.monospaced()).help(x.path)
                        Spacer()
                        Button("Recolocar") { model.proposeReplaceGone([x]) }.controlSize(.mini)
                            .disabled(!inDepot(x)).help(inDepot(x) ? "Atalho da pasta global de volta em \(Model.toolName(x.tool))" : "Não está na pasta global: o conteúdo só existia ali")
                        Button("Lembrar") { model.resolveGone([x], remember: true) }.controlSize(.mini)
                        Button("Dispensar") { model.resolveGone([x], remember: false) }.controlSize(.mini)
                    }
                }
                if g.count > 8 { Text("e mais \(g.count - 8)").font(.caption).foregroundStyle(skin.muted) }
                HStack {
                    Button("Recolocar todas") { model.proposeReplaceGone(g.filter(inDepot)) }.controlSize(.small).disabled(!g.contains(where: inDepot))
                    Button("Lembrar todas") { model.resolveGone(g, remember: true) }.controlSize(.small)
                    Button("Dispensar todas") { model.resolveGone(g, remember: false) }.controlSize(.small)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func inDepot(_ g: GoneExposure) -> Bool { !g.isAlias && model.items.contains { $0.inDepot && $0.dir == g.dir && $0.kind == g.kind } }
}

/// Linha discreta no detalhe: a mesma skill existe com outro conteudo em outras ferramentas.
struct OtherVersionsLine: View {
    let model: Model
    let item: CatalogItem
    @Environment(\.skin) private var skin

    var body: some View {
        let others = IssueGuide.otherVersions(of: item, in: model.items)
        if !others.isEmpty {
            HStack(spacing: 6) {
                Text("Outra versão em: \(Set(others.flatMap { $0.harnesses.isEmpty ? ["pasta global"] : $0.harnesses.map(Model.toolName) }).sorted().joined(separator: ", "))")
                    .font(.caption).foregroundStyle(skin.muted)
                Button("Comparar…") { model.comparing = Model.ItemGroup(items: [item, others[0]]) }.controlSize(.mini)
            }
        }
    }
}
