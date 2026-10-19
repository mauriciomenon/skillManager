import Foundation

/// Referencias POR SKILL dentro da config de uma ferramenta (pedido do usuario: "remover e arrumar na config da ferramenta").
/// Ao remover uma skill, essas entradas ficam apontando para o nada. Formatos conhecidos (vistos nesta maquina):
/// - Codex `~/.codex/config.toml`: blocos `[[skills.config]]` com `path = ".../SKILL.md"` e `enabled`.
/// - Claude Code `~/.claude/settings.json`: `"skillOverrides": { "<skill>": "off" }`.
/// A edicao e textual (preserva o resto do arquivo como o usuario o escreveu) e CONFERIDA relendo; escrita so via `Backup.safeEdit`.
public struct ConfigRef: Identifiable, Equatable, Sendable {
    /// `jsonOff`: nome desligado num settings JSON de outra ferramenta (`ToolConfig.jsonFamilies`; qual = `family`).
    /// `ignoredLocation`: pasta inteira em `ignoredSkillsLocations` do Copilot (`key` = a pasta). SO LEITURA: o app nao edita.
    public enum Kind: String, Sendable { case codexSkillPath, claudeOverride, jsonOff, ignoredLocation }
    public var id: String { "\(kind.rawValue)|\(tool)|\(key)|\(file)" + (project.map { "|" + $0 } ?? "") }
    public let kind: Kind
    public let file: String
    public let key: String        // caminho do SKILL.md (Codex) ou nome da skill (Claude e JSON)
    public let value: String      // "enabled = false" / "off" / "disabled" / "deny"
    public let orphan: Bool       // a skill a que se refere nao existe mais para essa ferramenta
    public var family: String? = nil
    /// Raiz do projeto aprovado cuja config (`JSONSkillConfig.project`) tem a entrada; nil = config global.
    public var project: String? = nil
    /// `ignoredLocation`: a pasta resolvida e o alvo resolvido de cada item dela (calculados UMA vez, fora da main thread, em `jsonRefs`).
    public var resolved: [String]? = nil
    /// Familia de config (= id da ferramenta) dona da entrada.
    public var tool: String { family ?? (kind == .codexSkillPath ? "codex" : "claude-code") }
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
        ".copilot/settings.json", ".config/kilo/kilo.jsonc", ".config/opencode/opencode.jsonc", ".omp/agent/config.yml",
        ".vibe/config.toml", ".openclaw/openclaw.json",
    ]
    /// Restaurar: YAML/TOML so se o leitor minimo entende o arquivo inteiro (com as chaves da familia, se for de uma). Outros: sim.
    static func readable(_ rel: String, _ b: [UInt8]) -> Bool {
        let f = jsonFamilies.first { $0.file == rel && $0.format != .json }
        if rel.hasSuffix(".toml") { return (try? ListText.toml(b, key: f?.path[0] ?? "\u{0}")) != nil }
        if rel.hasSuffix(".yaml") || rel.hasSuffix(".yml") { return (try? ListText.yaml(b, parent: f?.path[0] ?? "\u{0}", key: f?.path.last ?? "\u{0}")) != nil }
        return true
    }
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
        codexBlocks(text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")).compactMap { b in b.path.map { ($0, b.enabled) } }
    }

    /// Cabecalho de tabela TOML sem o comentario: `[skills] # x` -> `[skills]`; `[[skills.config]]  # y` -> `[[skills.config]]`. nil = nao e cabecalho.
    static func tomlHeader(_ line: String) -> String? {
        let t = stripTomlComment(line.trimmingCharacters(in: .whitespaces))
        guard t.hasPrefix("["), t.hasSuffix("]") else { return nil }
        return t
    }
    /// Tira `# comentario` fora de aspas e os espacos das pontas.
    static func stripTomlComment(_ s: String) -> String {
        var inQuote: Character?, out = ""
        for c in s {
            if let q = inQuote { if c == q { inQuote = nil } }
            else if c == "\"" || c == "'" { inQuote = c }
            else if c == "#" { break }
            out.append(c)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Aspas da string TOML de varias linhas (`"""`/`'''`) aberta no INICIO de cada linha (0 = fora) e no fim do texto.
    /// Cabecalho e chave so valem em linha que comeca fora de string (`[[skills.config]]` dentro de `"""` e texto, nao tabela).
    /// `depth`: colchetes/chaves abertos no INICIO de cada linha (valor de varias linhas: `x = [\n [1],\n]`); so com 0 a linha e
    /// cabecalho ou chave. `end` != 0 tambem quando algum colchete ficou sem fechar.
    static func tomlStringStates(_ lines: [String]) -> (starts: [UInt8], depth: [Int], end: UInt8) {
        var q: UInt8 = 0, starts: [UInt8] = [], d = 0, depth: [Int] = []
        for l in lines {
            starts.append(q); depth.append(d)
            let c = Array(l.utf8)
            var i = 0
            func triple(_ x: UInt8) -> Bool { i + 2 < c.count && c[i] == x && c[i + 1] == x && c[i + 2] == x }
            while i < c.count {
                if q != 0 {
                    if q == 0x22 && c[i] == 0x5C { i += 2; continue }
                    guard triple(q) else { i += 1; continue }
                    i += 3
                    var extra = 0                                     // `""""` fecha com uma aspa de conteudo antes
                    while extra < 2, i < c.count, c[i] == q { i += 1; extra += 1 }
                    q = 0
                    continue
                }
                let ch = c[i]
                if ch == 0x23 { break }
                if ch == 0x5B || ch == 0x7B { d += 1 } else if ch == 0x5D || ch == 0x7D { d -= 1 }
                guard ch == 0x22 || ch == 0x27 else { i += 1; continue }
                if triple(ch) { q = ch; i += 3; continue }
                i += 1                                                // string de uma linha
                while i < c.count && c[i] != ch { if ch == 0x22 && c[i] == 0x5C { i += 1 }; i += 1 }
                i += 1
            }
        }
        return (starts, depth, q != 0 ? q : d != 0 ? 0x5B : 0)
    }
    /// U+0000–U+001F ou DEL: invalido cru em string TOML/YAML; nome/caminho assim e recusado (o app nao grava o que nao confere).
    static func hasControl(_ s: String) -> Bool { s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F } }
    /// Linha que comeca fora de string e de valor de varias linhas.
    static func tomlTop(_ lines: [String]) -> [Bool] {
        let s = tomlStringStates(lines)
        return zip(s.starts, s.depth).map { $0 == 0 && $1 == 0 }
    }

    /// O editor textual so entende `skills.config` como blocos `[[skills.config]]` sem subtabela. `[skills]` + `"config" = []`,
    /// `skills.config = ...`, `skills = {...}`, `[skills.config]` ou `[skills.config.x]` (subtabela de um bloco): RECUSA.
    static func checkCodexShape(_ lines: [String], _ top: [Bool]) throws {
        let bad = EditError.unexpectedFormat("config.toml do Codex (skills.config escrito em outra forma; edite à mão)")
        var table = ""
        for (n, raw) in lines.enumerated() where top[n] {      // dentro de `"""`/`'''` ou de valor de varias linhas: nao e chave
            if let t = tomlTable(raw) {                        // `[ skills ] # comentario` tambem e a tabela skills
                guard let name = t.name else { throw bad }     // chave com escape: o app nao normaliza
                table = name
                if (name == "skills.config" && !t.array) || name.hasPrefix("skills.config.") { throw bad }
                continue
            }
            let l = stripTomlComment(raw)
            guard !l.isEmpty else { continue }
            guard let key = tomlKey(String(l.split(separator: "=", maxSplits: 1).first ?? "")) else { throw bad }
            if (table == "skills" && (key == "config" || key.hasPrefix("config.")))
                || (table.isEmpty && (key == "skills" || key == "skills.config" || key.hasPrefix("skills.config."))) { throw bad }
        }
    }
    /// Chave TOML normalizada: `"skills" . config` / `'skills'.config` -> `skills.config` (pontas sem espaco, aspas tiradas).
    /// Escape (`\`) ou aspas sem fechar: nil (quem chama recusa ou ignora).
    static func tomlKey(_ s: String) -> String? {
        guard !s.contains("\\") else { return nil }
        var parts: [String] = [], cur = "", q: Character?
        for c in s {
            if let open = q {
                // `"a.b"` e UMA chave: o ponto citado vira U+0001 para nunca igualar a.b (ex.: `[["skills.config"]]` nao e skills.config)
                if c == open { q = nil } else { cur.append(c == "." ? "\u{1}" : c) }
                continue
            }
            if c == "\"" || c == "'" { q = c } else if c == "." { parts.append(cur.trimmingCharacters(in: .whitespaces)); cur = "" } else { cur.append(c) }
        }
        guard q == nil else { return nil }
        return (parts + [cur.trimmingCharacters(in: .whitespaces)]).joined(separator: ".")
    }
    /// Cabecalho `[x]` / `[[x]]` com o nome normalizado (`tomlKey`; nil = escape). nil = a linha nao e cabecalho.
    static func tomlTable(_ line: String) -> (name: String?, array: Bool)? {
        guard let h = tomlHeader(line) else { return nil }
        let array = h.hasPrefix("[[") && h.hasSuffix("]]"), n = array ? 2 : 1
        return (tomlKey(String(h.dropFirst(n).dropLast(n))), array)
    }
    /// String TOML de uma linha sem escape (`"x"` ou `'x'`); outra coisa: nil.
    static func tomlString(_ v: String) -> String? {
        guard v.count >= 2, let q = v.first, q == "\"" || q == "'", v.last == q, !v.hasPrefix(String(repeating: q, count: 3)) else { return nil }
        let s = String(v.dropFirst().dropLast())
        return s.contains(q) || (q == "\"" && s.contains("\\")) ? nil : s
    }

    private struct Block { var range: Range<Int>; var path: String?; var enabled: String }
    private static func codexBlocks(_ lines: [String]) -> [Block] {
        var out: [Block] = [], i = 0
        let top = tomlTop(lines)
        while i < lines.count {
            guard top[i], let h = tomlTable(lines[i]), h.array, h.name == "skills.config" else { i += 1; continue }
            var j = i + 1, path: String?, enabled = ""
            // o bloco vai ate o proximo cabecalho; `[` dentro de um valor de varias linhas (`extra = [\n [1],\n]`) nao e cabecalho
            while j < lines.count, !(top[j] && lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("[")) {
                defer { j += 1 }
                guard top[j] else { continue }
                // so a chave EXATA (`path2`/`enabledx` nao); `enabled = false # nota` tambem e desligado
                let kv = stripTomlComment(lines[j]).split(separator: "=", maxSplits: 1)
                guard kv.count == 2, let k = tomlKey(String(kv[0])) else { continue }
                let v = kv[1].trimmingCharacters(in: .whitespaces)
                if k == "path" { path = tomlString(v) }
                if k == "enabled" { enabled = "enabled = " + v }
            }
            out.append(Block(range: i..<j, path: path, enabled: enabled))
            i = j
        }
        return out
    }

    /// Remove os blocos cujo `path` esta em `paths` (com as linhas em branco que os seguem ate o proximo cabecalho).
    public static func removeCodexRefs(_ text: String, paths: Set<String>) throws -> String {
        let orig = text.components(separatedBy: "\n")
        let st0 = tomlStringStates(orig)
        guard st0.end == 0 else { throw EditError.unexpectedFormat("config.toml do Codex (string ou lista de várias linhas sem fechar)") }
        try checkCodexShape(orig, tomlTop(orig))
        var lines = orig
        let drop = codexBlocks(lines).filter { $0.path.map(paths.contains) == true }
        for b in drop.reversed() { lines.removeSubrange(b.range) }
        let out = lines.joined(separator: "\n")
        let before = codexRefs(text).map(\.path).filter { !paths.contains($0) }
        guard codexRefs(out).map(\.path) == before else { throw EditError.verifyFailed("config.toml do Codex") }
        // Conferencia estrutural: fora dos blocos tirados, cada linha igual byte a byte e no MESMO estado de string; nada aberto.
        let kept = orig.indices.filter { k in !drop.contains { $0.range.contains(k) } }
        // tirou o unico bloco (sem linha em branco antes): "" e zero linhas, nao uma linha vazia
        let outLines = out.isEmpty && kept.isEmpty ? [] : out.components(separatedBy: "\n")
        let st1 = tomlStringStates(outLines)
        guard outLines == kept.map({ orig[$0] }), st1.starts == kept.map({ st0.starts[$0] }), st1.depth == kept.map({ st0.depth[$0] }), st1.end == 0 else {
            throw EditError.verifyFailed("config.toml do Codex")
        }
        return out
    }

    /// Acrescenta um bloco `enabled = false` por caminho (tira antes os blocos ja existentes desses caminhos).
    /// Caminho com aspas, barra invertida ou caractere de controle e recusado: evita injetar TOML (o leitor tambem nao desescapa).
    /// `skills.config` escrito de outro jeito (`checkCodexShape`, feito em `removeCodexRefs`): acrescentar blocos deixaria o TOML invalido.
    public static func addCodexOff(_ text: String, paths: Set<String>) throws -> String {
        guard !paths.isEmpty else { return text }
        guard !paths.contains(where: { hasControl($0) || $0.contains { "\"\\".contains($0) } }) else {
            throw EditError.unexpectedFormat("caminho da skill (aspas, barra invertida ou caractere de controle)")
        }
        var out = try removeCodexRefs(text, paths: paths)
        let base = out, before = codexRefs(out).map(\.path)
        if !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
        for p in paths.sorted() { out += "\n[[skills.config]]\nenabled = false\npath = \"\(p)\"\n" }
        let after = codexRefs(out)
        guard out.hasPrefix(base), tomlStringStates(out.components(separatedBy: "\n")).end == 0,   // so acrescentou, fora de string
              after.map(\.path) == before + paths.sorted(),
              after.suffix(paths.count).allSatisfy({ $0.enabled == "enabled = false" }) else { throw EditError.verifyFailed("config.toml do Codex") }
        return out
    }

    /// Desliga (`off = true`) ou religa skills SO no Codex, editando `~/.codex/config.toml` com backup.
    /// `skillFiles` = caminhos dos SKILL.md (o Codex resolve atalhos dos dois lados, entao o caminho real serve).
    /// Religar remove TODO bloco da skill: tanto o caminho real quanto um caminho por atalho que aponte para ela.
    public static func setCodexOff(_ skillFiles: Set<String>, off: Bool, home: URL, backup: Backup) throws {
        let file = codexFile(home: home)
        if !off && !FileManager.default.fileExists(atPath: file.path) { return }      // sem config: nada desligado
        // Sem config ainda: nasce JA com o conteudo final, atomico e sem sobrescrever (se o Codex criar no meio, falha e nada muda).
        if off && !FileManager.default.fileExists(atPath: file.path) {
            return try Backup.createNew(file, Data(try addCodexOff("", paths: skillFiles).utf8))
        }
        try backup.safeEdit(file, reason: off ? "codex-off" : "codex-on") { old in
            guard let raw = String(data: old, encoding: .utf8) else { throw EditError.unexpectedFormat("config.toml do Codex") }
            // CRLF: edita em LF e devolve CRLF (antes `[[skills.config]]\r` nao era cabecalho: a skill parecia ligada e desligar
            // duplicava o bloco -- caca de 15/10). `\r` solto (sem `\n`) e recusado.
            return Data(try withLF(raw) { s in
                if off { return try addCodexOff(s, paths: skillFiles) }
                // compara pela PASTA resolvida: resolvingSymlinksInPath nao resolve nada se o SKILL.md em si nao existir
                func dir(_ p: String) -> String { URL(fileURLWithPath: p).deletingLastPathComponent().resolvingSymlinksInPath().path }
                let real = Set(skillFiles.map(dir))
                let drop = Set(codexRefs(s).map(\.path).filter { real.contains(dir($0)) })
                return try removeCodexRefs(s, paths: drop.union(skillFiles))
            }.utf8)
        }
    }
    /// Edita em LF e devolve no fim de linha do arquivo (CRLF fica CRLF). `\r` solto = recusa.
    static func withLF(_ raw: String, _ edit: (String) throws -> String) throws -> String {
        let crlf = raw.contains("\r\n"), s = raw.replacingOccurrences(of: "\r\n", with: "\n")
        guard !s.contains("\r") else { throw EditError.unexpectedFormat("config.toml do Codex (fim de linha misturado)") }
        let out = try edit(s)
        return crlf ? out.replacingOccurrences(of: "\n", with: "\r\n") : out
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
            // compara o nome DECODIFICADO (`"a\"b"` e a skill a"b), como `claudeOverrides` o leu
            guard let name = try JSONSerialization.jsonObject(with: Data(("\"" + ns.substring(with: m.range(at: 2)) + "\"").utf8), options: .fragmentsAllowed) as? String
            else { throw EditError.unexpectedFormat("settings.json (chave em skillOverrides)") }
            if names.contains(name) { continue }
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
        // `{}` numa linha so (settings.json recem-criado): nao ha linha "{" para ancorar; objeto vazio vira o bloco direto
        if (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?.isEmpty == true {
            base = "{\n  \"skillOverrides\": {\n  }\n}" + (text.hasSuffix("\n") ? "\n" : "")
        }
        if !base.contains("\"skillOverrides\"") {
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
    /// `project`: edita a config DESSE projeto. Desligar grava em `.claude/settings.local.json` (pessoal, o Claude nao a versiona:
    /// nao muda o settings.json do time); religar tira a chave de cada arquivo do projeto que a tem (local e compartilhado).
    /// `skillOverrides` vale em qualquer arquivo de settings (doc oficial, settings-reference: escopo "Any file").
    public static func setClaudeOff(_ names: Set<String>, off: Bool, home: URL, backup: Backup, project: URL? = nil) throws {
        guard let project else {
            let f = claudeFile(home: home)
            // maquina nova: o Claude ainda nao criou o settings.json (antes: erro Cocoa cru do safeEdit)
            guard FileManager.default.fileExists(atPath: f.path) else { if off { try Backup.createNew(f, try editJSONOff(nil, names: names, off: true, family: claudeJSON)) }; return }
            try backup.safeEdit(f, reason: off ? "claude-off" : "claude-on") { old in try editClaude(old, names: names, off: off) }
            return
        }
        let files = claudeProjectFiles(project)
        for f in files { try confine(f, to: project) }
        let fm = FileManager.default
        if off {
            guard fm.fileExists(atPath: files[0].path) else { try Backup.createNew(files[0], try editJSONOff(nil, names: names, off: true, family: claudeJSON)); return }
            try backup.safeEdit(files[0], reason: "claude-off-projeto") { old in try editClaude(old, names: names, off: true) }
            return
        }
        for f in files where fm.fileExists(atPath: f.path) {
            let has = Set(try claudeOverrides(try String(contentsOf: f, encoding: .utf8)).keys).intersection(names)
            if has.isEmpty { continue }
            try backup.safeEdit(f, reason: "claude-on-projeto") { old in try editClaude(old, names: has, off: false) }
        }
    }
    /// `skillOverrides` pelo editor JSON comum (o mesmo do OpenCode): aceita `{}`, bloco vazio numa linha, CRLF, BOM; confere relendo.
    /// Override do usuario com outro valor ("on", "name-only"...): RECUSA, como no OpenCode (desfazer apagaria a regra dele).
    static let claudeJSON = JSONSkillConfig(family: "claude-code", name: "Claude", file: ".claude/settings.json", path: ["skillOverrides"],
                                            kind: .permissionDeny, offValue: "off")
    private static func editClaude(_ old: Data, names: Set<String>, off: Bool) throws -> Data {
        try editJSONOff(old, names: names, off: off, family: claudeJSON)
    }
    /// Arquivos de settings do Claude no projeto: o pessoal (onde o app grava) primeiro, depois o compartilhado.
    public static func claudeProjectFiles(_ project: URL) -> [URL] {
        [project.appendingPathComponent(".claude/settings.local.json"), project.appendingPathComponent(".claude/settings.json")]
    }

    /// Chaves de `skillOverrides` em "off" (nome ou pasta da skill). `project` nil = SO a config global (as de projeto nao contam).
    public static func claudeOffKeys(_ refs: [ConfigRef], project: String? = nil) -> Set<String> {
        Set(refs.filter { $0.kind == .claudeOverride && $0.value == "off" && $0.project == project }.map(\.key))
    }
    /// POR QUE o Claude nao carrega a skill: as chaves de override que a pegam (nome e/ou pasta) e se o plugin dela esta desligado.
    /// Fonte unica para marcar "desligada" e para religar (tirar so o nome deixava desligada pela pasta ou pelo plugin).
    public static func claudeOffCause(_ i: CatalogItem, offKeys: Set<String>, disabledPluginRoots: [String]) -> (keys: Set<String>, plugin: Bool) {
        let plugin = i.kind == .plugin && i.keys.contains { k in disabledPluginRoots.contains { k == $0 || k.hasPrefix($0 + "/") } }
        return (offKeys.intersection([i.name, i.dir]), plugin)
    }

    /// Marca em cada item as ferramentas cuja CONFIG o desliga (Claude: `skillOverrides` "off" pelo nome ou pasta; Codex:
    /// `enabled = false` pelo caminho do SKILL.md). Caminhos comparados com atalhos resolvidos, como o proprio Codex faz
    /// (codex-rs `config/src/skills_config.rs` e `ext/skills/src/loader/host.rs` canonizam os dois lados). Idempotente.
    /// Pastas (atalhos resolvidos, como o Codex compara) com `enabled = false` no config.toml.
    public static func codexOffDirs(_ refs: [ConfigRef]) -> Set<String> {
        Set(refs.filter { $0.kind == .codexSkillPath && $0.value.filter { !$0.isWhitespace } == "enabled=false" }
            .map { URL(fileURLWithPath: $0.key).deletingLastPathComponent().resolvingSymlinksInPath().path })
    }
    /// Quais SKILL.md gravar no config.toml para estas copias. Desligar: so as que AINDA estao ligadas (a desligada a mao antes fica
    /// de fora, e assim o desfazer nao a religa). Religar com `only` (o que a leva desligou): so esses; sem `only`: todas.
    public static func codexFiles(copies: [String], off: Bool, refs: [ConfigRef], only: Set<String>? = nil) -> Set<String> {
        let all = Set(copies.map { $0 + "/SKILL.md" })
        if off {
            let d = codexOffDirs(refs)
            return all.filter { !d.contains(URL(fileURLWithPath: $0).deletingLastPathComponent().resolvingSymlinksInPath().path) }
        }
        return only.map { all.intersection($0) } ?? all
    }

    public static func applyingConfigOff(_ items: [CatalogItem], refs: [ConfigRef], disabledPluginRoots: [String] = []) -> [CatalogItem] {
        let claude = claudeOffKeys(refs)
        let codex = codexOffDirs(refs)
        return items.map { item in
            var i = item
            var off = Set<String>()
            let why = claudeOffCause(i, offKeys: claude, disabledPluginRoots: disabledPluginRoots)
            if !why.keys.isEmpty || why.plugin { off.formUnion(i.harnesses.filter { $0.hasPrefix("claude-code") }) }
            // TODAS as copias que o Codex ve: com uma so desligada ele ainda carrega a outra (global + projeto); a que so o Claude ve nao conta
            // sem tocar no disco (roda na main, por item): as copias ja sao caminhos REAIS do scanner (resolvingSymlinksInPath), e
            // `codexOffDirs` resolve o lado da config uma vez (revisao 11, P-17: setItems fazia ~700 realpath na main por publicacao)
            if !codex.isEmpty, i.codexCopies.allSatisfy({ codex.contains($0) }) {
                off.formUnion(i.harnesses.filter { $0.hasPrefix("codex") })
            }
            // JSON por nome (Gemini, Qwen, Droid, Copilot, Crush, OpenCode)
            for f in jsonFamilies where !jsonOffCause(i, family: f.family, refs: refs).isEmpty {
                off.formUnion(i.harnesses.filter { $0.hasPrefix(f.family) })
            }
            if ignoredByLocation(i, refs: refs) { off.formUnion(i.harnesses.filter { $0.hasPrefix(copilotFamily) }) }
            i.configOff = off
            return i
        }
    }

    // MARK: Plugins do Claude (`enabledPlugins`: "plugin@loja": true/false)
    /// Plugins instalados (chaves de `~/.claude/plugins/installed_plugins.json`). Arquivo ausente = nenhum; ilegivel PROPAGA.
    public static func installedClaudePlugins(home: URL) throws -> [String] {
        let f = home.appendingPathComponent(".claude/plugins/installed_plugins.json")
        guard FileManager.default.fileExists(atPath: f.path) else { return [] }
        guard let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any],
              let plugins = obj["plugins"] as? [String: Any] else { throw EditError.unexpectedFormat("installed_plugins.json") }
        return plugins.keys.sorted()
    }

    /// Pastas instaladas (atalhos resolvidos) dos plugins DESLIGADOS em `enabledPlugins`: as skills la dentro o Claude nao carrega.
    /// Arquivos ausentes = nenhum; ilegivel PROPAGA.
    public static func disabledPluginRoots(home: URL) throws -> [String] {
        let s = claudeFile(home: home), f = home.appendingPathComponent(".claude/plugins/installed_plugins.json")
        guard FileManager.default.fileExists(atPath: s.path), FileManager.default.fileExists(atPath: f.path) else { return [] }
        let off = Set(try claudePlugins(String(contentsOf: s, encoding: .utf8)).filter { !$0.value }.keys)
        guard !off.isEmpty else { return [] }
        guard let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any],
              let plugins = obj["plugins"] as? [String: Any] else { throw EditError.unexpectedFormat("installed_plugins.json") }
        return plugins.filter { off.contains($0.key) }.values.compactMap { $0 as? [[String: Any]] }.flatMap { $0 }
            .compactMap { ($0["installPath"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } }
    }

    public static func claudePlugins(_ text: String) throws -> [String: Bool] {
        guard let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw EditError.unexpectedFormat("settings.json") }
        return (obj["enabledPlugins"] as? [String: Any] ?? [:]).compactMapValues { $0 as? Bool }
    }

    /// Liga/desliga plugins no bloco `enabledPlugins` (uma entrada por linha). Plugin ausente do bloco e acrescentado.
    /// Conferido: o JSON novo = antigo com essas chaves trocadas, nada mais muda.
    public static func setClaudePlugins(_ text: String, _ changes: [String: Bool]) throws -> String {
        guard !changes.isEmpty else { return text }
        guard changes.keys.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || "@._:-".contains($0) } }) else {
            throw EditError.unexpectedFormat("nome de plugin")
        }
        // editor JSON comum (aceita `{}`, bloco vazio numa linha, CRLF, BOM; confere relendo): desliga e liga em dois passos
        var d = Data(text.utf8)
        let offs = Set(changes.filter { !$0.value }.keys), ons = Set(changes.filter { $0.value }.keys)
        if !offs.isEmpty { d = try editJSONOff(d, names: offs, off: true, family: claudePluginsJSON) }
        if !ons.isEmpty { d = try editJSONOff(d, names: ons, off: false, family: claudePluginsJSON) }
        return String(decoding: d, as: UTF8.self)
    }
    static let claudePluginsJSON = JSONSkillConfig(family: "claude-code", name: "Claude", file: ".claude/settings.json", path: ["enabledPlugins"], kind: .flagMap)

    /// Liga/desliga plugins inteiros no Claude Code (`~/.claude/settings.json`, com backup). Nao toca nas pastas dos plugins.
    public static func setClaudePlugins(_ changes: [String: Bool], home: URL, backup: Backup) throws {
        let f = claudeFile(home: home)
        guard FileManager.default.fileExists(atPath: f.path) else { try Backup.createNew(f, Data(try setClaudePlugins("{}\n", changes).utf8)); return }
        try backup.safeEdit(f, reason: "claude-plugins") { old in
            guard let s = String(data: old, encoding: .utf8) else { throw EditError.unexpectedFormat("settings.json") }
            return Data(try setClaudePlugins(s, changes).utf8)
        }
    }

    // MARK: Leitura e limpeza
    /// Todas as referencias. Arquivo ausente = sem referencias; ilegivel/invalido PROPAGA. `claudeSkills` = nomes que o Claude enxerga hoje.
    public static func refs(home: URL, claudeSkills: Set<String>, projects: [String] = []) throws -> [ConfigRef] {
        var out = try globalRefs(home: home, claudeSkills: claudeSkills)
        // Claude por projeto aprovado: os dois settings (pessoal e compartilhado); entrada marcada com `project`
        for p in projects {
            for f in claudeProjectFiles(URL(fileURLWithPath: p)) where FileManager.default.fileExists(atPath: f.path) {
                for (k, v) in try claudeOverrides(try String(contentsOf: f, encoding: .utf8)).sorted(by: { $0.key < $1.key }) {
                    out.append(ConfigRef(kind: .claudeOverride, file: f.path, key: k, value: v, orphan: false, project: p))
                }
            }
        }
        return out
    }
    private static func globalRefs(home: URL, claudeSkills: Set<String>) throws -> [ConfigRef] {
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

    /// Remove as referencias escolhidas, um arquivo por vez, com backup antes. Devolve quantas DE FATO sairam (relido no arquivo).
    @discardableResult
    public static func clean(_ refs: [ConfigRef], backup: Backup) throws -> Int {
        var n = 0
        // pasta ignorada do Copilot e so leitura; e divide o arquivo com `disabledSkills` (o grupo por arquivo nao pode mistura-las)
        for (file, rs) in Dictionary(grouping: refs.filter { $0.kind != .ignoredLocation }, by: \.file) {
            let keys = Set(rs.map(\.key)), url = URL(fileURLWithPath: file)
            if let p = rs[0].project { try confine(url, to: URL(fileURLWithPath: p)) }   // config de projeto: mesma regra de `setJSONOff`
            if rs[0].kind == .jsonOff, let f = rs[0].family.flatMap(jsonFamily) {   // tirar da lista = religar
                // a ferramenta mescla os arquivos irmaos: a mesma entrada no outro continuaria valendo (ambiguo: recusa)
                for other in mergedSiblings(rs[0], f) where FileManager.default.fileExists(atPath: other.path) {
                    let dup = keys.intersection(try offList(try Data(contentsOf: other), f))
                    guard dup.isEmpty else {
                        throw EditError.unexpectedFormat("\(dup.sorted().joined(separator: ", ")) também está em \(other.path) (o \(f.name) lê e mescla os dois): edite à mão")
                    }
                }
                try backup.safeEdit(url, reason: "tool-config") { old in
                    let new = try editJSONOff(old, names: keys, off: false, family: f)
                    n += keys.intersection(try offList(old, f)).subtracting(try offList(new, f)).count
                    return new
                }
                continue
            }
            try backup.safeEdit(url, reason: "tool-config") { old in
                guard let s = String(data: old, encoding: .utf8) else { throw EditError.unexpectedFormat(file) }
                if rs[0].kind == .codexSkillPath {
                    let out = try withLF(s) { try removeCodexRefs($0, paths: keys) }
                    n += codexRefs(s).count - codexRefs(out).count
                    return Data(out.utf8)
                }
                let out = try removeClaudeOverrides(s, names: keys)
                n += try claudeOverrides(s).count - claudeOverrides(out).count
                return Data(out.utf8)
            }
        }
        return n
    }
}
