import Foundation

/// Roots escaneados por padrao (app e CLI compartilham). O deposito canonico vem primeiro e e OBRIGATORIO: o dedupe por caminho
/// real mantem o primeiro root, e a ausencia dele nunca pode parecer "harness nao instalado".
/// ponytail: lista fixa ate o catalogo de harnesses (ciclo B) assumir.
public enum StandardRoots {
    public static func all(home: URL = FileManager.default.homeDirectoryForCurrentUser, lock: LockFile = .standard()) -> [Root] {
        [Root(tool: "agents", url: lock.skillsDir, required: true),
         Root(tool: "claude", url: home.appendingPathComponent(".claude/skills")),
         Root(tool: "codex", url: home.appendingPathComponent(".codex/skills"))]
            + SkillScanner.pluginRoots(under: pluginBase(home: home))
    }

    public static func pluginBase(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".claude/plugins")
    }
}
