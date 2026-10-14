import SwiftUI
import SkillCore

/// Compara o SKILL.md de duas copias da "mesma" skill (mesmo nome, conteudo diferente): o que a primeira tem e a segunda nao (-)
/// e vice-versa (+). Somente leitura: o app nao escolhe qual vale.
struct CompareSheet: View {
    let a: CatalogItem, b: CatalogItem
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var diff: TextDiff.Result?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Comparar “\(a.name)”").font(.title3.weight(.semibold))
            Group {
                Text("− \(a.key)  (\(a.harnesses.joined(separator: ", ")))").foregroundStyle(skin.bad)
                Text("+ \(b.key)  (\(b.harnesses.joined(separator: ", ")))").foregroundStyle(skin.ok)
            }.font(.caption.monospaced()).textSelection(.enabled)
            if let error { Text(error).foregroundStyle(skin.bad) }
            if let d = diff {
                Text(d.removed + d.added == 0 ? "SKILL.md iguais (a diferença está em outros arquivos da pasta)." : "−\(d.removed) +\(d.added) linha(s) no SKILL.md")
                    .font(.caption).foregroundStyle(skin.muted)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(d.lines.enumerated()), id: \.offset) { _, l in
                            Text(l).font(.caption.monospaced()).foregroundStyle(l.hasPrefix("+") ? skin.ok : skin.bad).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.textSelection(.enabled)
                }.background(skin.panel)
            } else if error == nil { ProgressView().controlSize(.small) }
            HStack { Spacer(); Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 820, height: 600)
        .task {
            let ka = a.key, kb = b.key
            do { diff = try await Task.detached { TextDiff.lines(from: try SkillDoc.read(dir: ka), to: try SkillDoc.read(dir: kb), max: 2000) }.value }
            catch { self.error = "SKILL.md ilegível: \(error)" }
        }
    }
}
