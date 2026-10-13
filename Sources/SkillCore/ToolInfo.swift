import Foundation

/// Como uma ferramenta (Claude Code, Codex, Cursor...) esta instalada nesta maquina: quem a gerencia (brew, npm, bun, pnpm, instalador
/// proprio, app, Mac App Store) e onde esta o executavel. Melhor esforco, sobre evidencia do disco; "nao encontrada" e uma resposta valida.
public struct ToolInfo: Identifiable, Sendable, Equatable {
    public var id: String { spec }
    public let spec: String          // id no catalogo (`claude-code`)
    public let name: String          // nome de exibicao
    public let found: URL?           // executavel ou .app encontrado
    public let manager: String       // "Homebrew", "npm (global)", "Mac App Store"...
}

public enum ToolDetect {
    /// Nome do executavel quando difere do id do catalogo.
    static let binaryAliases: [String: [String]] = [
        "claude-code": ["claude"], "cursor": ["cursor-agent", "cursor"], "gemini-cli": ["gemini"], "github-copilot": ["copilot"],
        "antigravity": ["agy"], "continue": ["cn"], "kilo": ["kilo"], "kilocode": ["kilo", "kilocode"], "droid": ["droid"], "pi": ["pi"],
    ]

    /// Quem gerencia, pelo caminho RESOLVIDO do executavel.
    public static func classify(resolved p: String, home: String) -> String {
        if p.contains("/Cellar/") || p.contains("/homebrew/") { return "Homebrew" }
        if p.contains("/.bun/") { return "bun" }
        if p.contains("/pnpm") { return "pnpm" }
        if p.contains("/.volta/") { return "Volta" }
        if p.contains("/node_modules/") || p.contains("/.npm-global/") || p.contains("/lib/node_modules") { return "npm (global)" }
        if p.contains("/.cargo/bin") { return "cargo" }
        if p.contains("/.local/share/uv") || p.contains("/.local/share/pipx") || p.contains("/.local/pipx") { return "pipx/uv" }
        if p.hasPrefix(home + "/.local/share/") || p.hasPrefix(home + "/.local/lib/") { return "instalador próprio (auto-atualiza)" }
        if p.contains(".app/") { return "app (.app)" }
        return "caminho solto: \((p as NSString).deletingLastPathComponent)"
    }

    public static func info(_ s: HarnessSpec, env: [String: String] = ProcessInfo.processInfo.environment,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser, includeSystemDirs: Bool = true) -> ToolInfo {
        let fm = FileManager.default
        let names = (binaryAliases[s.id] ?? []) + [s.id]
        for d in SkillsCLI.searchDirs(env: env, home: home, includeSystem: includeSystemDirs) {
            for n in names {
                let bin = d.appendingPathComponent(n)
                if fm.isExecutableFile(atPath: bin.path) {
                    let real = bin.resolvingSymlinksInPath()
                    return ToolInfo(spec: s.id, name: s.name, found: bin, manager: classify(resolved: real.path, home: home.path))
                }
            }
        }
        for base in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
            let app = base.appendingPathComponent("\(s.name).app")
            if fm.fileExists(atPath: app.path) {
                let mas = fm.fileExists(atPath: app.appendingPathComponent("Contents/_MASReceipt").path)
                return ToolInfo(spec: s.id, name: s.name, found: app, manager: mas ? "Mac App Store" : "app (instalador/arrastado para Applications)")
            }
        }
        return ToolInfo(spec: s.id, name: s.name, found: nil, manager: "não encontrada (só existe a pasta de skills)")
    }
}
