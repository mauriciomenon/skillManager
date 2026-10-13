import Foundation

/// Referencias POR SKILL dentro da config de uma ferramenta (pedido do usuario: "remover e arrumar na config da ferramenta").
/// Ao remover uma skill, essas entradas ficam apontando para o nada. Formatos conhecidos (vistos nesta maquina):
/// - Codex `~/.codex/config.toml`: blocos `[[skills.config]]` com `path = ".../SKILL.md"` e `enabled`.
/// - Claude Code `~/.claude/settings.json`: `"skillOverrides": { "<skill>": "off" }`.
/// A edicao e textual (preserva o resto do arquivo como o usuario o escreveu) e CONFERIDA relendo; escrita so via `Backup.safeEdit`.
public struct ConfigRef: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case codexSkillPath, claudeOverride
        public var tool: String { self == .codexSkillPath ? "codex" : "claude-code" }
    }
    public var id: String { "\(kind.rawValue)|\(key)" }
    public let kind: Kind
    public let file: String
    public let key: String        // caminho do SKILL.md (Codex) ou nome da skill (Claude)
    public let value: String      // "enabled = false" / "off"
    public let orphan: Bool       // a skill a que se refere nao existe mais para essa ferramenta
}

public enum ToolConfig {
    public enum EditError: Error, CustomStringConvertible {
        case unexpectedFormat(String), verifyFailed(String)
        public var description: String {
            switch self {
            case .unexpectedFormat(let f): "Formato inesperado em \(f): nada foi alterado. Edite à mão."
            case .verifyFailed(let f): "Depois de editar, \(f) não ficou como esperado: nada foi gravado."
            }
        }
    }

    /// Configs PRINCIPAIS das ferramentas (pedido: backup "de suas configs principais (somente)"). Relativas ao HOME; so as que existem
    /// entram no backup. Nada de credenciais a parte (`.claude.json`, `auth.json`, tokens): so o arquivo de configuracao de cada uma.
    public static let mainConfigPaths = [
        ".claude/settings.json", ".codex/config.toml", ".hermes/config.yaml", ".gemini/settings.json", ".cursor/cli-config.json",
        ".config/opencode/opencode.json", ".factory/settings.json", ".qwen/settings.json", ".kimi/config.toml", ".config/goose/config.yaml",
        ".pi/agent/settings.json", ".omp/agent/settings.json", ".continue/config.yaml", ".config/crush/crush.json",
    ]
    public static func mainConfigs(home: URL) -> [URL] {
        mainConfigPaths.map { home.appendingPathComponent($0) }.filter {
            (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    public static func codexFile(home: URL) -> URL { home.appendingPathComponent(".codex/config.toml") }
    public static func claudeFile(home: URL) -> URL { home.appendingPathComponent(".claude/settings.json") }

    // MARK: Codex (TOML, so o necessario: blocos [[skills.config]])
    /// (caminho, linha `enabled` crua) de cada bloco `[[skills.config]]`.
    public static func codexRefs(_ text: String) -> [(path: String, enabled: String)] {
        codexBlocks(text.components(separatedBy: "\n")).compactMap { b in b.path.map { ($0, b.enabled) } }
    }

    private struct Block { var range: Range<Int>; var path: String?; var enabled: String }
    private static func codexBlocks(_ lines: [String]) -> [Block] {
        var out: [Block] = [], i = 0
        while i < lines.count {
            guard lines[i].trimmingCharacters(in: .whitespaces) == "[[skills.config]]" else { i += 1; continue }
            var j = i + 1, path: String?, enabled = ""
            while j < lines.count, !lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                let t = lines[j].trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("path"), let q1 = t.firstIndex(of: "\""), let q2 = t.lastIndex(of: "\""), q1 < q2 { path = String(t[t.index(after: q1)..<q2]) }
                if t.hasPrefix("enabled") { enabled = t }
                j += 1
            }
            out.append(Block(range: i..<j, path: path, enabled: enabled))
            i = j
        }
        return out
    }

    /// Remove os blocos cujo `path` esta em `paths` (com as linhas em branco que os seguem ate o proximo cabecalho).
    public static func removeCodexRefs(_ text: String, paths: Set<String>) throws -> String {
        var lines = text.components(separatedBy: "\n")
        let drop = codexBlocks(lines).filter { $0.path.map(paths.contains) == true }
        for b in drop.reversed() { lines.removeSubrange(b.range) }
        let out = lines.joined(separator: "\n")
        let before = codexRefs(text).map(\.path).filter { !paths.contains($0) }
        guard codexRefs(out).map(\.path) == before else { throw EditError.verifyFailed("config.toml do Codex") }
        return out
    }

    // MARK: Claude Code (JSON; edicao por linha dentro de "skillOverrides", conferida com JSONSerialization)
    public static func claudeOverrides(_ text: String) throws -> [String: String] {
        guard let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw EditError.unexpectedFormat("settings.json") }
        return (obj["skillOverrides"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
    }

    public static func removeClaudeOverrides(_ text: String, names: Set<String>) throws -> String {
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("\"skillOverrides\"") && $0.hasSuffix("{") }),
              let end = lines[(start + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("}") })
        else { throw EditError.unexpectedFormat("settings.json (skillOverrides precisa de uma entrada por linha)") }
        let entry = try NSRegularExpression(pattern: #"^(\s*)"((?:[^"\\]|\\.)*)"\s*:\s*("(?:[^"\\]|\\.)*")\s*,?\s*$"#)
        var kept: [String] = []
        for l in lines[(start + 1)..<end] {
            let ns = l as NSString
            guard let m = entry.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) else {
                if l.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                throw EditError.unexpectedFormat("settings.json (linha não reconhecida em skillOverrides)")
            }
            if names.contains(ns.substring(with: m.range(at: 2))) { continue }
            kept.append(ns.substring(with: m.range(at: 1)) + "\"" + ns.substring(with: m.range(at: 2)) + "\": " + ns.substring(with: m.range(at: 3)))
        }
        let body = kept.enumerated().map { $0.offset < kept.count - 1 ? $0.element + "," : $0.element }
        lines.replaceSubrange((start + 1)..<end, with: body)
        let out = lines.joined(separator: "\n")
        // Conferencia: o JSON novo e o antigo menos as chaves removidas (nada mais mudou de valor).
        guard let a = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary,
              let b = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? NSDictionary else { throw EditError.verifyFailed("settings.json") }
        let expected = a.mutableCopy() as! NSMutableDictionary
        let ov = (expected["skillOverrides"] as? NSDictionary)?.mutableCopy() as? NSMutableDictionary ?? [:]
        ov.removeObjects(forKeys: Array(names))
        expected["skillOverrides"] = ov
        guard expected.isEqual(to: b as! [AnyHashable: Any]) else { throw EditError.verifyFailed("settings.json") }
        return out
    }

    /// Acrescenta `"<nome>": "off"` em skillOverrides (cria o bloco se nao existir). Ja presente com outro valor: vira "off".
    /// Conferido: o JSON novo = antigo + essas chaves em "off", nada mais muda.
    public static func addClaudeOverrides(_ text: String, names: Set<String>) throws -> String {
        guard !names.isEmpty else { return text }
        var base = text
        if !text.contains("\"skillOverrides\"") {
            // bloco novo logo depois da primeira linha "{"
            var lines = text.components(separatedBy: "\n")
            guard let open = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "{" }) else { throw EditError.unexpectedFormat("settings.json") }
            let hasMore = lines[(open + 1)...].contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("}") }
            lines.insert(contentsOf: ["  \"skillOverrides\": {", "  }" + (hasMore ? "," : "")], at: open + 1)
            base = lines.joined(separator: "\n")
        }
        let current = try claudeOverrides(base)
        var lines = try removeClaudeOverrides(base, names: Set(current.keys).intersection(names)).components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("\"skillOverrides\"") && $0.hasSuffix("{") }),
              let end = lines[(start + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("}") })
        else { throw EditError.unexpectedFormat("settings.json (skillOverrides precisa de uma entrada por linha)") }
        var entries = lines[(start + 1)..<end].map { $0.hasSuffix(",") ? String($0.dropLast()) : $0 }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let indent = String(lines[start].prefix { $0 == " " }) + "  "
        for n in names.sorted() {
            let esc = n.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            entries.append("\(indent)\"\(esc)\": \"off\"")
        }
        lines.replaceSubrange((start + 1)..<end, with: entries.enumerated().map { $0.offset < entries.count - 1 ? $0.element + "," : $0.element })
        let out = lines.joined(separator: "\n")
        guard let a = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let b = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? NSDictionary else { throw EditError.verifyFailed("settings.json") }
        var expected = a
        var ov = a["skillOverrides"] as? [String: Any] ?? [:]
        for n in names { ov[n] = "off" }
        expected["skillOverrides"] = ov
        guard (expected as NSDictionary).isEqual(to: b as! [AnyHashable: Any]) else { throw EditError.verifyFailed("settings.json") }
        return out
    }

    /// Desliga (`off = true`) ou religa skills SO no Claude Code, editando `~/.claude/settings.json` com backup.
    /// Nao toca nos arquivos da skill, nas outras ferramentas nem no lock do `skills`.
    public static func setClaudeOff(_ names: Set<String>, off: Bool, home: URL, backup: Backup) throws {
        try backup.safeEdit(claudeFile(home: home), reason: off ? "claude-off" : "claude-on") { old in
            guard let s = String(data: old, encoding: .utf8) else { throw EditError.unexpectedFormat("settings.json") }
            return Data((off ? try addClaudeOverrides(s, names: names) : try removeClaudeOverrides(s, names: names)).utf8)
        }
    }

    // MARK: Leitura e limpeza
    /// Todas as referencias. Arquivo ausente = sem referencias; ilegivel/invalido PROPAGA. `claudeSkills` = nomes que o Claude enxerga hoje.
    public static func refs(home: URL, claudeSkills: Set<String>) throws -> [ConfigRef] {
        var out: [ConfigRef] = []
        let fm = FileManager.default
        let cx = codexFile(home: home)
        if fm.fileExists(atPath: cx.path) {
            for r in codexRefs(try String(contentsOf: cx, encoding: .utf8)) {
                out.append(ConfigRef(kind: .codexSkillPath, file: cx.path, key: r.path, value: r.enabled, orphan: !fm.fileExists(atPath: r.path)))
            }
        }
        let cl = claudeFile(home: home)
        if fm.fileExists(atPath: cl.path) {
            for (k, v) in try claudeOverrides(try String(contentsOf: cl, encoding: .utf8)).sorted(by: { $0.key < $1.key }) {
                let bare = String(k.split(separator: ":").last ?? Substring(k))     // "plugin:skill" -> "skill"
                out.append(ConfigRef(kind: .claudeOverride, file: cl.path, key: k, value: v, orphan: !claudeSkills.contains(k) && !claudeSkills.contains(bare)))
            }
        }
        return out
    }

    /// Remove as referencias escolhidas, um arquivo por vez, com backup antes. Devolve quantas foram removidas.
    @discardableResult
    public static func clean(_ refs: [ConfigRef], backup: Backup) throws -> Int {
        var n = 0
        for (file, rs) in Dictionary(grouping: refs, by: \.file) {
            let keys = Set(rs.map(\.key))
            try backup.safeEdit(URL(fileURLWithPath: file), reason: "tool-config") { old in
                guard let s = String(data: old, encoding: .utf8) else { throw EditError.unexpectedFormat(file) }
                return Data((rs[0].kind == .codexSkillPath ? try removeCodexRefs(s, paths: keys) : try removeClaudeOverrides(s, names: keys)).utf8)
            }
            n += rs.count
        }
        return n
    }
}
