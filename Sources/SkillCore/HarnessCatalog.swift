import Foundation

/// Onde o diretorio GLOBAL de skills de uma ferramenta mora. Espelha o contrato do upstream (`agents.ts`), incluindo variaveis
/// de ambiente (CODEX_HOME, CLAUDE_CONFIG_DIR...) e XDG.
public enum GlobalDir: Sendable, Equatable {
    case home(String)                                        // ~/<sub>
    case xdgConfig(String)                                   // $XDG_CONFIG_HOME (ou ~/.config) / <sub>
    case env(String, fallback: String, sub: String)          // $VAR (ou ~/<fallback>) / <sub>
    case openclaw                                            // primeiro que existir: ~/.openclaw, ~/.clawdbot, ~/.moltbot
    case none                                                // sem diretorio global (so projeto)
}

public struct HarnessSpec: Sendable, Equatable {
    public let id: String          // identificador estavel (usado em exposure.tool e skill_compat)
    public let name: String
    public let projectDir: String  // relativo a raiz do projeto
    public let global: GlobalDir
}

/// Catalogo versionado de ferramentas = ALLOWLIST de CAMINHOS de skills (leitura). Nao diz como editar a config da ferramenta
/// (isso o upstream nao prova): capacidade de edicao e uma decisao separada, por ferramenta e por campo.
public enum Harnesses {
    public static var all: [HarnessSpec] { HarnessCatalogData.entries }
    /// Catalogo gerado + correcoes locais: o conjunto completo de ferramentas que o app conhece (a UI lista daqui).
    public static var everything: [HarnessSpec] { all + supplement }

    /// Caminhos reais que existem e o upstream nao lista (corrigidos a mao). Cada linha precisa de evidencia local.
    static let supplement: [HarnessSpec] = [
        HarnessSpec(id: "codex-home", name: "Codex (~/.codex)", projectDir: ".codex/skills", global: .env("CODEX_HOME", fallback: ".codex", sub: "skills")),
        // oh-my-pi: ~/.omp/agent/skills existe nesta maquina; o upstream nao lista (docs/tool-skill-configs.md)
        HarnessSpec(id: "omp", name: "oh-my-pi", projectDir: ".omp/skills", global: .home(".omp/agent/skills")),
    ]

    public static func globalDir(_ s: HarnessSpec, home: URL, env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        func nonEmpty(_ k: String) -> String? { env[k].map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } }
        switch s.global {
        case .none: return nil
        case .home(let sub): return home.appendingPathComponent(sub)
        case .xdgConfig(let sub):
            let base = nonEmpty("XDG_CONFIG_HOME").map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".config")
            return base.appendingPathComponent(sub)
        case .env(let name, let fallback, let sub):
            let base = nonEmpty(name).map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(fallback)
            return base.appendingPathComponent(sub)
        case .openclaw:
            for d in [".openclaw", ".clawdbot", ".moltbot"] where FileManager.default.fileExists(atPath: home.appendingPathComponent(d).path) {
                return home.appendingPathComponent(d).appendingPathComponent("skills")
            }
            return home.appendingPathComponent(".openclaw/skills")
        }
    }

    /// Um root GLOBAL por FERRAMENTA do catalogo cujo diretorio EXISTE (somente leitura). Caminhos compartilhados NAO sao
    /// deduplicados aqui: as 23 ferramentas "universais" leem o mesmo `~/.agents/skills`, e cada relacao ferramenta x caminho
    /// precisa virar uma exposicao (e o que mostra que uma skill "so Claude" esta visivel para 23 outras). Quem deduplica e o
    /// INVENTARIO (por caminho real), no scanner.
    public static func roots(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             env: [String: String] = ProcessInfo.processInfo.environment) -> [Root] {
        let fm = FileManager.default
        return (all + supplement).compactMap { s in
            guard let dir = globalDir(s, home: home, env: env), present(dir, fm) else { return nil }
            return Root(tool: s.id, url: dir)
        }
    }

    /// Pasta que existe OU atalho quebrado (volume desmontado). `fileExists` segue o atalho: sem isto a raiz quebrada sumia AQUI e
    /// o scanner nunca a via como ilegivel, entao as exposicoes dela saiam do inventario sem aviso (revisao 10, Codex 10).
    static func present(_ dir: URL, _ fm: FileManager) -> Bool { fm.fileExists(atPath: dir.path) || brokenLinkOnPath(dir, fm) }

    /// O caminho (que nao existe) passa por um atalho QUEBRADO: o proprio dir ou um ANCESTRAL (`~/.config` -> volume desmontado;
    /// revisao 11). Pasta simplesmente ausente = ferramenta nao instalada. Custo: com `~/.config` quebrado, toda ferramenta XDG
    /// aparece ilegivel (melhor que sumir em silencio, invariante 3b).
    static func brokenLinkOnPath(_ dir: URL, _ fm: FileManager) -> Bool {
        var p = dir.standardizedFileURL
        while p.path != "/" {
            if (try? fm.destinationOfSymbolicLink(atPath: p.path)) != nil, !fm.fileExists(atPath: p.path) { return true }
            p.deleteLastPathComponent()
        }
        return false
    }

    /// Heuristica: `~/.<x>/skills` e `~/.config/<x>/skills` que existem e NAO estao no catalogo. So CANDIDATOS: nunca sao
    /// escaneados nem editados sem aprovacao explicita do usuario (`Database.approveRoot`).
    public static func candidates(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                  known: [Root], env: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        let fm = FileManager.default
        var knownPaths = Set(known.map { $0.url.resolvingSymlinksInPath().path })
        for s in all + supplement { if let d = globalDir(s, home: home, env: env) { knownPaths.insert(d.resolvingSymlinksInPath().path) } }
        var out: [URL] = []
        func scanDirs(_ base: URL, hidden: Bool) {
            // so CANDIDATOS (sugestao de pasta para aprovar), nunca inventario: HOME ilegivel = nenhuma sugestao
            guard let names = try? fm.contentsOfDirectory(atPath: base.path) else { return }
            for n in names.sorted() where hidden ? n.hasPrefix(".") : !n.hasPrefix(".") {
                // `~/.<x>/skills` e `~/.<x>/agent/skills` (ex.: pi)
                for sub in ["skills", "agent/skills"] {
                    let skills = base.appendingPathComponent(n).appendingPathComponent(sub)
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: skills.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    if !knownPaths.contains(skills.resolvingSymlinksInPath().path) { out.append(skills) }
                }
            }
        }
        scanDirs(home, hidden: true)
        scanDirs(home.appendingPathComponent(".config"), hidden: false)
        return out
    }

    /// Roots de PROJETO (`<projeto>/<projectDir>`) que existem para um projeto aprovado explicitamente. Nunca varre o HOME.
    public static func projectRoots(_ project: URL) -> [Root] {
        let fm = FileManager.default
        // Sem dedupe (como em `roots`): as ferramentas "universais" compartilham `.agents/skills` e CADA relacao ferramenta x caminho
        // precisa virar exposicao, senao `incompatibleExposures` subestima justamente o caso que importa.
        return (all + supplement).compactMap { s in
            let dir = project.appendingPathComponent(s.projectDir)
            return present(dir, fm) ? Root(tool: s.id, url: dir, scope: "project", projectRoot: project.path) : nil
        }
    }
}
