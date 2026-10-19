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
                Text("Apagadas fora do app: por você, por outro app ou por acidente. Se foi de propósito, lembre como retirada: se o `skills update` recolocar, o app propõe tirar de novo. A skill continua na pasta global.")
                    .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(g.prefix(8)) { x in
                    HStack(spacing: 6) {
                        Text("\(x.dir) · \(Model.toolName(x.tool))").font(.caption.monospaced()).help(x.path)
                        Spacer()
                        Button("Lembrar") { model.resolveGone([x], remember: true) }.controlSize(.mini)
                        Button("Dispensar") { model.resolveGone([x], remember: false) }.controlSize(.mini)
                    }
                }
                if g.count > 8 { Text("e mais \(g.count - 8)").font(.caption).foregroundStyle(skin.muted) }
                HStack {
                    Button("Lembrar todas") { model.resolveGone(g, remember: true) }.controlSize(.small)
                    Button("Dispensar todas") { model.resolveGone(g, remember: false) }.controlSize(.small)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
        }
    }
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
