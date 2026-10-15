import Foundation

/// Roots escaneados: o deposito canonico (OBRIGATORIO, sempre primeiro: o dedupe por caminho real mantem o primeiro root),
/// os roots do catalogo que existem, plugins do Claude Code, e o que o USUARIO aprovou (candidatos e projetos).
public enum StandardRoots {
    public static func all(home: URL = FileManager.default.homeDirectoryForCurrentUser, lock: LockFile = .standard(),
                           env: [String: String] = ProcessInfo.processInfo.environment,
                           approved: Approved = Approved(), neverSawLock: Bool = false) -> [Root] {
        // Maquina nova (o app NUNCA viu um lock, e nao existe nem lock nem pasta global): pasta ausente = vazia, nao "sumiu".
        // Se o app ja viu um lock, a pasta ausente continua abortando o scan (o incidente de 12/10).
        let fm = FileManager.default
        let fresh = neverSawLock && !fm.fileExists(atPath: lock.skillsDir.path) && !fm.fileExists(atPath: lock.url.path)
        let depot = Root(tool: "agents", url: lock.skillsDir, required: !fresh)
        let catalog = Harnesses.roots(home: home, env: env)
        let extras = approved.candidates.map { Root(tool: $0.tool, url: URL(fileURLWithPath: $0.path)) }
        let projects = approved.projects.flatMap { Harnesses.projectRoots(URL(fileURLWithPath: $0)) }
        return [depot] + catalog + extras + SkillScanner.pluginRoots(under: pluginBase(home: home)) + projects
    }

    public static func pluginBase(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".claude/plugins")
    }

    /// Aprovacoes explicitas do usuario (tabela `approved_root`).
    public struct Approved: Sendable {
        public var candidates: [(tool: String, path: String)] = []
        public var projects: [String] = []
        public init(candidates: [(tool: String, path: String)] = [], projects: [String] = []) { self.candidates = candidates; self.projects = projects }
    }
}
