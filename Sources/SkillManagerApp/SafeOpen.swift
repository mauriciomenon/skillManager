import AppKit
import UniformTypeIdentifiers

/// Abrir SKILL.md de terceiros com seguranca. `NSWorkspace.open` direto num caminho de skill baixada podia EXECUTAR algo: o SKILL.md
/// pode ser um atalho para um .app/.command. Aqui: resolve o atalho, exige arquivo comum de texto com extensao .md e abre num
/// editor de texto (nunca deixa o sistema escolher pelo tipo do alvo). Qualquer outra coisa: so mostra no Finder.
enum SafeOpen {
    /// Devolve false (e mostra no Finder) quando nao e seguro abrir.
    @discardableResult
    static func skillMarkdown(_ url: URL) -> Bool {
        let real = url.resolvingSymlinksInPath()
        // Sem exigir UTI de texto: sem app de Markdown registrado o .md vira `dyn.*` e ia para o Finder. A seguranca vem do editor
        // de TEXTO explicito abaixo (o tipo do alvo nunca escolhe o app), de ser arquivo comum e nao executavel.
        let values = try? real.resourceValues(forKeys: [.isRegularFileKey])
        guard values?.isRegularFile == true, real.pathExtension.lowercased() == "md",
              !FileManager.default.isExecutableFile(atPath: real.path) else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return false
        }
        // editor de TEXTO explicito: o app padrao para .md e escolha do usuario, mas nunca o tipo do alvo de um atalho
        let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) ?? URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([real], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}
