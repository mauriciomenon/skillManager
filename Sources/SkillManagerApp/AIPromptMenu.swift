import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SkillCore

/// Submenu "Exportar prompt para IA" da linha de uma skill (interface nova e classica). O texto vai para a area de transferencia
/// e, se o usuario quiser, para um .md; o app nunca o envia a lugar nenhum.
struct AIPromptMenu: View {
    let model: Model
    let item: CatalogItem
    var body: some View {
        Menu("Exportar prompt para IA") {
            ForEach(AIPrompt.Kind.allCases, id: \.self) { k in Button(k.menuLabel) { model.exportPrompt(k, item) } }
        }
    }
}

extension Model {
    func exportPrompt(_ kind: AIPrompt.Kind, _ item: CatalogItem) {
        Task {
            var issues: [(code: String, severity: String, detail: String)] = [], gaps: [String] = []
            if let db {
                do { issues = try await db.detail(of: item).issues } catch { gaps.append("avisos ilegíveis: \(error)") }
            }
            let key = item.key
            let text: String?
            do { text = try await Task.detached { try SkillDoc.read(dir: key) }.value } catch { text = nil; gaps.append("SKILL.md ilegível") }
            let prompt = AIPrompt.build(kind, item: item, issues: issues, skillMD: text)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(prompt, forType: .string)
            note("prompt “\(kind.menuLabel.dropLast())” de \(item.name) copiado para a área de transferência" + (gaps.isEmpty ? "" : " (\(gaps.joined(separator: "; ")))"))
            let alert = NSAlert()
            alert.messageText = "Prompt copiado"
            alert.informativeText = "Cole na sua IA. O app não envia o texto a lugar nenhum."
            alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Salvar .md…")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "prompt-\(kind.rawValue)-\(item.dir.isEmpty ? item.name : item.dir).md"
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do { try Data(prompt.utf8).write(to: url, options: .atomic); note("prompt salvo em \(url.lastPathComponent)") }
            catch { note("não salvou o prompt: \(error.localizedDescription)") }
        }
    }
}
