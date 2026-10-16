import Foundation

/// Ferramentas que desligam UMA skill pelo NOME num settings JSON (pesquisa em `docs/tool-skill-configs.md`).
/// Uma tabela so: arquivo (relativo ao HOME), caminho da chave e o formato do valor.
/// - `.nameArray`: lista de nomes desligados (`["a", "b"]`).
/// - `.permissionDeny`: objeto nome -> permissao; desligada = `"deny"`. Religar tira SO essa chave (as outras entradas ficam).
/// - `.excludePaths`: lista de caminhos (pi); desligada = `"-<caminho>"`. Outras entradas (`+x`, `!glob`, inclusoes) ficam.
/// Edicao TEXTUAL minima (`JSONText`): so o trecho do campo-alvo muda; ordem, recuo, comentarios e virgula sobrando (JSONC) ficam.
/// Estrutura que o leitor nao entende e RECUSADA: o app nunca grava um arquivo que nao entende por inteiro.
/// `format` `.yaml`: `path` = [pai, chave]; `.toml`: [chave de raiz] (ambos via `ListText`); edicao textual com o mesmo cuidado (so as linhas da lista mudam).
public struct JSONSkillConfig: Sendable, Equatable {
    /// `.entryEnabled` (OpenClaw): objeto nome -> objeto da skill; desligada = membro `enabled: false`. Os outros membros da entrada
    /// (apiKey, env...) nunca mudam; religar tira SO `enabled` (e a entrada inteira se ela so tinha isso).
    /// `.flagMap` (enabledPlugins do Claude): objeto nome -> booleano; desligado = `false`, ligado = `true` (o app troca so booleano).
    public enum Kind: Sendable, Equatable { case nameArray, permissionDeny, excludePaths(root: String), entryEnabled, flagMap }
    public enum Format: Sendable, Equatable { case json, json5, yaml, toml }
    public let family: String     // id do catalogo (HarnessCatalogData) = familia de config
    public let name: String       // nome para a interface
    public let file: String       // relativo ao HOME
    public let path: [String]     // chaves ate o valor
    public let kind: Kind
    public var format: Format = .json
    /// Config do PROJETO (relativa a raiz de um projeto aprovado), mesmo formato e chave; nil = a ferramenta nao documenta uma.
    public var project: String? = nil
    /// Outros nomes que a ferramenta TAMBEM le e mescla (global / projeto). Ler: todos. Editar: so se existir um so (senao recusa).
    public var alts: [String] = []
    public var projectAlts: [String] = []
    /// `.permissionDeny`: o valor que o APP grava e que conta como desligada ("deny" no OpenCode/Kilo; "off" no skillOverrides do Claude).
    public var offValue: String = "deny"
    var isList: Bool { format == .yaml || format == .toml }
    /// Valor no fim de `path` e lista (senao objeto).
    var isArray: Bool { kind == .nameArray || byPath }
    /// Desliga por caminho (pi), nao pelo nome.
    var byPath: Bool { if case .excludePaths = kind { true } else { false } }
}

extension ToolConfig {
    public static let jsonFamilies: [JSONSkillConfig] = [
        // `project`: arquivo do projeto documentado (docs/tool-skill-configs.md, coluna "projeto")
        .init(family: "gemini-cli", name: "Gemini CLI", file: ".gemini/settings.json", path: ["skills", "disabled"], kind: .nameArray, project: ".gemini/settings.json"),
        .init(family: "qwen-code", name: "Qwen Code", file: ".qwen/settings.json", path: ["skills", "disabled"], kind: .nameArray, project: ".qwen/settings.json"),
        .init(family: "droid", name: "Droid", file: ".factory/settings.json", path: ["disabledSkills"], kind: .nameArray, project: ".factory/settings.json"),
        // Copilot: settings.local.json sobrepoe settings.json e `disabledSkills` e UNIAO dos niveis (docs cli-config-dir-reference)
        .init(family: "github-copilot", name: "Copilot CLI", file: ".copilot/settings.json", path: ["disabledSkills"], kind: .nameArray, project: ".github/copilot/settings.json",
              projectAlts: [".github/copilot/settings.local.json"]),
        // Crush: na mesma pasta le `.crush.json` e `crush.json` e mescla (`.crush.json` vence; internal/config/load.go lookupConfigs)
        // ponytail: `crushrc`/`.crushrc` (config em shell) e pastas acima do projeto nao contam
        .init(family: "crush", name: "Crush", file: ".config/crush/crush.json", path: ["options", "disabled_skills"], kind: .nameArray, project: "crush.json",
              projectAlts: [".crush.json"]),
        // OpenCode: le `opencode.json` e `opencode.jsonc` e mescla por chave (jsonc depois; packages/core/src/config/discovery.ts `names`)
        // ponytail: com os dois, a leitura soma os "deny" (um "allow" no jsonc sobrepondo o json nao conta); editar ja e recusado
        .init(family: "opencode", name: "OpenCode", file: ".config/opencode/opencode.json", path: ["permission", "skill"], kind: .permissionDeny, project: "opencode.json",
              alts: [".config/opencode/opencode.jsonc"], projectAlts: ["opencode.jsonc"]),
        .init(family: "kilo", name: "Kilo Code", file: ".config/kilo/kilo.jsonc", path: ["permission", "skill"], kind: .permissionDeny, project: ".kilo/kilo.jsonc"),
        // ponytail: HERMES_HOME e perfis (~/.hermes/profiles) nao contam; so o arquivo padrao
        .init(family: "hermes-agent", name: "Hermes", file: ".hermes/config.yaml", path: ["skills", "disabled"], kind: .nameArray, format: .yaml),
        .init(family: "omp", name: "oh-my-pi", file: ".omp/agent/config.yml", path: ["skills", "ignoredSkills"], kind: .nameArray, format: .yaml, project: ".omp/config.yml"),
        // ponytail: VIBE_HOME nao conta; glob/`re:` do Vibe so pelo nome exato
        .init(family: "mistral-vibe", name: "Mistral Vibe", file: ".vibe/config.toml", path: ["disabled_skills"], kind: .nameArray, format: .toml, project: ".vibe/config.toml"),
        // pi desliga por CAMINHO (`-<caminho>`); a pasta global dele e ~/.agents/skills (catalogo)
        // ponytail: `.pi/settings.json` (projeto, caminhos relativos a `.pi`) nao conta; `jsonOffCause` do pi supoe o arquivo global
        .init(family: "pi", name: "pi", file: ".pi/agent/settings.json", path: ["skills"], kind: .excludePaths(root: ".agents/skills")),
        // OpenClaw le SO ~/.openclaw/openclaw.json (src/config/state-dir.ts: ~/.clawdbot e "legado", so o doctor migra); por isso o
        // arquivo nao segue o "primeiro que existir" de GlobalDir.openclaw (que vale para a pasta de skills do upstream).
        // ponytail: OPENCLAW_CONFIG_PATH/OPENCLAW_STATE_DIR/perfis e `metadata.openclaw.skillKey` nao contam; so o nome
        .init(family: "openclaw", name: "OpenClaw", file: ".openclaw/openclaw.json", path: ["skills", "entries"], kind: .entryEnabled, format: .json5),
    ]
    public static func jsonFamily(_ family: String) -> JSONSkillConfig? { jsonFamilies.first { $0.family == family } }

    static func label(_ f: JSONSkillConfig) -> String { "\(f.file) do \(f.name)" }

    /// Texto JSON/JSONC lido ou erro claro (nunca "vazio" por engano).
    static func jsonText(_ b: [UInt8], _ f: JSONSkillConfig) throws -> JSONText {
        do { return try JSONText(b, json5: f.format == .json5) } catch { throw EditError.unexpectedFormat("\(label(f)) (JSON que o app não entende)") }
    }
    static func jsonObject(_ data: Data, _ f: JSONSkillConfig) throws -> [String: Any] {
        JSONText.any(try jsonText([UInt8](data), f).root) as? [String: Any] ?? [:]   // raiz e sempre objeto (o leitor recusa outra)
    }

    /// Valor no fim de `path` (nil = ausente). Pai que existe e nao e objeto: recusa.
    static func leaf(_ o: [String: Any], _ path: ArraySlice<String>, _ f: JSONSkillConfig) throws -> Any? {
        guard let k = path.first else { return nil }
        if path.count == 1 { return o[k] }
        guard let v = o[k] else { return nil }
        guard let child = v as? [String: Any] else { throw EditError.unexpectedFormat("\(label(f)) (\(k) não é objeto)") }
        return try leaf(child, path.dropFirst(), f)
    }

    /// Copia de `o` com `v` no fim de `path` (cria os pais que faltam). `v == nil` apaga a chave e os pais que ficarem vazios.
    static func setting(_ o: [String: Any], _ path: ArraySlice<String>, _ v: Any?, _ f: JSONSkillConfig) throws -> [String: Any] {
        var o = o
        guard let k = path.first else { return o }
        if path.count == 1 { o[k] = v; return o }
        guard let child = (o[k] ?? [String: Any]()) as? [String: Any] else { throw EditError.unexpectedFormat("\(label(f)) (\(k) não é objeto)") }
        let c = try setting(child, path.dropFirst(), v, f)
        o[k] = v == nil && c.isEmpty ? nil : c
        return o
    }

    /// Nomes desligados no valor lido (so `"deny"` conta como desligada no OpenCode).
    static func offNames(_ v: Any?, _ f: JSONSkillConfig) throws -> [String] {
        guard let v else { return [] }
        switch f.kind {
        case .nameArray, .excludePaths:
            guard let a = v as? [String] else { throw EditError.unexpectedFormat("\(label(f)) (\(f.path.joined(separator: ".")) não é lista de nomes)") }
            return f.kind == .nameArray ? a : a.filter { $0.hasPrefix("-") }.map { String($0.dropFirst()) }   // pi: so `-caminho` desliga
        case .permissionDeny:
            guard let d = v as? [String: Any] else { throw EditError.unexpectedFormat("\(label(f)) (\(f.path.joined(separator: ".")) não é objeto)") }
            return d.filter { ($0.value as? String) == f.offValue }.keys.sorted()
        case .flagMap:
            guard let d = v as? [String: Any] else { throw EditError.unexpectedFormat("\(label(f)) (\(f.path.joined(separator: ".")) não é objeto)") }
            return d.filter { ($0.value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && !$0.boolValue } ?? false }.keys.sorted()
        case .entryEnabled:
            guard let d = v as? [String: Any] else { throw EditError.unexpectedFormat("\(label(f)) (\(f.path.joined(separator: ".")) não é objeto)") }
            return try d.filter { k, e in
                guard let e = e as? [String: Any] else { throw EditError.unexpectedFormat("\(label(f)) (\(k) não é objeto)") }
                return isFalse(e["enabled"])
            }.keys.sorted()
        }
    }
    /// `false` booleano de verdade (o 0 numerico nao conta).
    static func isFalse(_ v: Any?) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && !$0.boolValue } ?? false }

    /// Conteudo novo do arquivo (`old == nil`: arquivo ainda nao existe). Nada muda = devolve `old` intacto.
    /// Conferido relendo: tudo menos o campo-alvo continua semanticamente igual ao antigo.
    public static func editJSONOff(_ old: Data?, names: Set<String>, off: Bool, family f: JSONSkillConfig) throws -> Data {
        if f.isList { return try editListOff(old, names: names, off: off, family: f) }
        var names = names
        if case .excludePaths = f.kind { names = Set(names.map { "-" + $0 }) }   // pi: entrada = `-<caminho>`
        let start = old.map { [UInt8]($0) } ?? Array("{}\n".utf8)
        let root = try jsonObject(Data(start), f)
        let p = f.path[...]
        let cur = try leaf(root, p, f)
        _ = try offNames(cur, f)   // formato do campo conferido antes de mexer
        let new: Any
        switch f.kind {
        case .nameArray, .excludePaths:
            let a = cur as? [String] ?? []
            new = off ? a + names.subtracting(a).sorted() : a.filter { !names.contains($0) }   // novos no fim; a ordem do usuario fica
        case .permissionDeny:
            var d = cur as? [String: Any] ?? [:]
            for n in names { if off { d[n] = f.offValue } else if (d[n] as? String) == f.offValue { d[n] = nil } }
            new = d
        case .flagMap:
            var d = cur as? [String: Any] ?? [:]
            for n in names { d[n] = NSNumber(value: !off) }
            new = d
        case .entryEnabled:
            var d = cur as? [String: Any] ?? [:]
            for n in names {
                var e = d[n] as? [String: Any] ?? [:]
                if off { e["enabled"] = false; d[n] = e }
                else if isFalse(e["enabled"]) { e["enabled"] = nil; d[n] = e.isEmpty ? nil : e }
            }
            new = d
        }
        // flagMap (plugins): ligar um ausente grava `true` (como fazia o editor antigo do Claude)
        if let old, cur == nil ? (!off && f.kind != .flagMap) : (cur as? NSObject)?.isEqual(new) == true { return old }
        // um passo por vez (cria o que falta no caminho, mexe em UM item), relendo o texto a cada passo
        var b = start
        for _ in 0..<1000 {
            guard let next = try jsonStep(try jsonText(b, f), names: names, off: off, f) else { break }
            b = next
        }
        // conferencia: relido, e sem o campo-alvo, e igual ao antigo sem o campo-alvo; o alvo tem exatamente a mudanca esperada
        let back = try jsonObject(Data(b), f)
        guard (try setting(back, p, cur, f) as NSDictionary).isEqual(to: try setting(root, p, cur, f)),
              let got = try leaf(back, p, f) as? NSObject, got.isEqual(new) else { throw EditError.verifyFailed(label(f)) }
        // JSON estrito continua estrito, e o leitor do sistema ve o mesmo que o nosso
        if let old, let strict = try? JSONSerialization.jsonObject(with: old) as? NSDictionary {
            guard strict.isEqual(to: root), (try? JSONSerialization.jsonObject(with: Data(b)) as? NSDictionary)?.isEqual(to: back) == true
            else { throw EditError.verifyFailed(label(f)) }
        }
        return Data(b)
    }

    /// Leitor do YAML/TOML desta familia; nao entendeu = erro claro (nada e gravado).
    static func listText(_ b: [UInt8], _ f: JSONSkillConfig) throws -> ListText {
        do { return f.format == .toml ? try ListText.toml(b, key: f.path[0]) : try ListText.yaml(b, parent: f.path[0], key: f.path[1]) }
        catch let e as ListText.Unreadable { throw EditError.unexpectedFormat("\(label(f)) (\(e.why))") }
    }
    /// Nomes desligados no arquivo desta familia (qualquer formato).
    static func offList(_ data: Data, _ f: JSONSkillConfig) throws -> [String] {
        if f.isList { return try listText([UInt8](data), f).items ?? [] }
        return try offNames(try leaf(try jsonObject(data, f), f.path[...], f), f)
    }

    /// Como `editJSONOff`, para YAML/TOML: um passo por vez relendo; conferido relendo (so a lista mudou, e como esperado).
    static func editListOff(_ old: Data?, names: Set<String>, off: Bool, family f: JSONSkillConfig) throws -> Data {
        if off, names.contains(where: hasControl) { throw EditError.unexpectedFormat("\(label(f)) (nome com caractere de controle)") }
        let start = old.map { [UInt8]($0) } ?? []
        let t0 = try listText(start, f)
        let cur = t0.items ?? []
        let new = off ? cur + names.subtracting(cur).sorted() : cur.filter { !names.contains($0) }
        if let old, new == cur { return old }
        var b = start
        for _ in 0..<1000 {
            guard let next = try listText(b, f).step(names: names, off: off) else { break }
            b = next
        }
        let back = try listText(b, f)
        let mine = Set(f.path.indices.map { f.path[...$0].joined(separator: ".") })
        guard back.items ?? [] == new, back.keys.filter({ !mine.contains($0) }) == t0.keys.filter({ !mine.contains($0) }) else {
            throw EditError.verifyFailed(label(f))
        }
        return Data(b)
    }

    /// Literal JSON de uma string (com escapes).
    static func jsonLiteral(_ s: String) -> [UInt8] {
        // escape a mao (RFC 8259: aspas, barra invertida e controles < 0x20): nao ha caminho de falha nem valor substituto
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where u.value < 0x20: out += String(format: "\\u%04x", u.value)
            default: out.unicodeScalars.append(u)
            }
        }
        return Array((out + "\"").utf8)
    }

    /// Proximo passo de edicao textual (nil = pronto): cria o objeto/lista que falta no caminho, ou poe/tira UM item do alvo.
    /// Valor no caminho de outro tipo, ou chave repetida (ambigua), RECUSA.
    static func jsonStep(_ t: JSONText, names: Set<String>, off: Bool, _ f: JSONSkillConfig) throws -> [UInt8]? {
        let bad = { (why: String) in EditError.unexpectedFormat("\(label(f)) (\(why))") }
        let lit = jsonLiteral, colon = Array(": ".utf8)
        var c = t.root, multi = true   // multi = estilo do pai de `c` (usado se `c` estiver vazio)
        for (n, k) in f.path.enumerated() {
            let hits = c.items.filter { $0.key == k }
            guard hits.count <= 1 else { throw bad("\(k) repetida") }
            let last = n == f.path.count - 1
            guard let v = hits.first?.value else {
                if !off { return nil }   // religar: nada a tirar
                return t.inserting(lit(k) + colon + Array((last && f.isArray ? "[]" : "{}").utf8), into: c, multiIfEmpty: multi)
            }
            multi = t.isMulti(c) ?? multi
            guard last else {
                guard v.open == JSONText.objectOpen else { throw bad("\(k) não é objeto") }
                c = v
                continue
            }
            switch f.kind {
            case .nameArray, .excludePaths:
                guard v.open == JSONText.arrayOpen else { throw bad("\(f.path.joined(separator: ".")) não é lista") }
                let have = v.items.map { $0.value.scalar as? String }
                if off {
                    guard let add = names.subtracting(have.compactMap { $0 }).sorted().first else { return nil }
                    return t.inserting(lit(add), into: v, multiIfEmpty: false)
                }
                return have.firstIndex { $0.map(names.contains) ?? false }.map { t.removing($0, from: v) }
            case .permissionDeny:
                guard v.open == JSONText.objectOpen else { throw bad("\(f.path.joined(separator: ".")) não é objeto") }
                for name in names.sorted() {
                    let idx = v.items.indices.filter { v.items[$0].key == name }
                    guard idx.count <= 1 else { throw bad("\(name) repetida") }
                    let h = idx.first.map { v.items[$0] }, deny = (h?.value.scalar as? String) == f.offValue
                    // regra do usuario ja existe ("ask"/"allow"/objeto): RECUSA. Trocar por "deny" e depois desfazer removeria a chave e
                    // apagaria a regra dele (revisao 8, Codex P1) -- o app so cria e remove a SUA entrada "deny"
                    if off, let h, !deny {
                        _ = h
                        throw bad("\(name) já tem uma regra própria em \(f.path.joined(separator: ".")); edite à mão")
                    }
                    if off, idx.isEmpty { return t.inserting(lit(name) + colon + lit(f.offValue), into: v, multiIfEmpty: multi) }
                    if !off, deny, let i = idx.first { return t.removing(i, from: v) }
                }
                return nil
            case .entryEnabled:
                guard v.open == JSONText.objectOpen else { throw bad("\(f.path.joined(separator: ".")) não é objeto") }
                for name in names.sorted() {
                    let idx = v.items.indices.filter { v.items[$0].key == name }
                    guard idx.count <= 1 else { throw bad("\(name) repetida") }
                    guard let i = idx.first else {
                        if off { return t.inserting(lit(name) + colon + Array("{ \"enabled\": false }".utf8), into: v, multiIfEmpty: multi) }
                        continue
                    }
                    let e = v.items[i].value
                    guard e.open == JSONText.objectOpen else { throw bad("\(name) não é objeto") }
                    let en = e.items.indices.filter { e.items[$0].key == "enabled" }
                    guard en.count <= 1 else { throw bad("\(name).enabled repetida") }
                    // so troca booleano (`true` -> `false`); outro tipo e configuracao do usuario: recusa
                    let text = en.first.map { String(decoding: t.b[e.items[$0].value.start..<e.items[$0].value.end], as: UTF8.self) }
                    if let text, text != "true" && text != "false" { throw bad("\(name).enabled não é booleano (o app não sobrescreve)") }
                    if off, let k = en.first, text == "true" { return t.replacing(e.items[k].value.start..<e.items[k].value.end, Array("false".utf8)) }
                    if off, en.isEmpty { return t.inserting(lit("enabled") + colon + Array("false".utf8), into: e, multiIfEmpty: false) }
                    // religar: tira SO `enabled`; a entrada inteira so se ela nao tem mais nada
                    if !off, let k = en.first, text == "false" { return e.items.count == 1 ? t.removing(i, from: v) : t.removing(k, from: e) }
                }
                return nil
            case .flagMap:
                guard v.open == JSONText.objectOpen else { throw bad("\(f.path.joined(separator: ".")) não é objeto") }
                let want = off ? "false" : "true"
                for name in names.sorted() {
                    let idx = v.items.indices.filter { v.items[$0].key == name }
                    guard idx.count <= 1 else { throw bad("\(name) repetida") }
                    guard let i = idx.first else { return t.inserting(lit(name) + colon + Array(want.utf8), into: v, multiIfEmpty: multi) }
                    let n = v.items[i].value, text = String(decoding: t.b[n.start..<n.end], as: UTF8.self)
                    guard text == "true" || text == "false" else { throw bad("\(name) não é booleano (o app não sobrescreve)") }
                    if text != want { return t.replacing(n.start..<n.end, Array(want.utf8)) }
                }
                return nil
            }
        }
        return nil
    }

    /// Desliga/religa skills SO nesta ferramenta, pelo nome, com backup. Arquivo ausente: desligar cria (atomico, sem sobrescrever);
    /// religar nao tem o que fazer.
    /// `project`: raiz de um projeto aprovado = edita a config DO PROJETO (`f.project`) em vez da global.
    public static func setJSONOff(_ names: Set<String>, off: Bool, family f: JSONSkillConfig, home: URL, backup: Backup, project: URL? = nil) throws {
        guard !names.isEmpty else { return }
        guard let file = try configURL(f, home: home, project: project) else { throw EditError.unexpectedFormat("\(f.name) não tem config de projeto") }
        if let project { try confine(file, to: project) }
        guard FileManager.default.fileExists(atPath: file.path) else {
            if off { try Backup.createNew(file, try editJSONOff(nil, names: names, off: true, family: f)) }
            return
        }
        try backup.safeEdit(file, reason: "\(f.family)-\(off ? "off" : "on")") { old in try editJSONOff(old, names: names, off: off, family: f) }
    }
    /// Projeto = repositorio de terceiros: o arquivo (ou uma pasta no caminho) pode ser um ATALHO para fora dele (ex.: para um
    /// dotfile do usuario) e o safeEdit escreve no alvo resolvido. So edita se o caminho resolvido continua DENTRO do projeto.
    /// (Na config GLOBAL seguir atalho e o certo: dotfiles linkados por stow/chezmoi.) Porta unica: `setJSONOff` e `clean`.
    static func confine(_ file: URL, to project: URL) throws {
        let root = project.resolvingSymlinksInPath().path + "/"
        let fm = FileManager.default
        // pasta existente mais proxima no caminho: o que for criado nasce embaixo dela
        var probe = file
        while !fm.fileExists(atPath: probe.path), probe.path != project.path, probe.path != "/" {
            // atalho QUEBRADO no caminho: fileExists diz "nao existe" e subir ate o projeto aprovaria um alvo de fora (revisao 11)
            if (try? fm.destinationOfSymbolicLink(atPath: probe.path)) != nil {
                throw EditError.unexpectedFormat("\(probe.path) é um atalho quebrado: o app não grava através dele")
            }
            probe = probe.deletingLastPathComponent()
        }
        guard probe.resolvingSymlinksInPath().path.hasPrefix(root) || probe.resolvingSymlinksInPath().path + "/" == root else {
            throw EditError.unexpectedFormat("\(file.path) aponta para fora do projeto (atalho): o app não grava")
        }
    }
    /// Os OUTROS arquivos que a ferramenta mescla com o desta entrada (global: `file` + `alts`; projeto: `project` + `projectAlts`).
    static func mergedSiblings(_ r: ConfigRef, _ f: JSONSkillConfig) -> [URL] {
        let rels = r.project == nil ? [f.file] + f.alts : f.project.map { [$0] + f.projectAlts } ?? []
        guard let me = rels.first(where: { r.file.hasSuffix("/" + $0) }) else { return [] }
        let base = URL(fileURLWithPath: String(r.file.dropLast(me.count)))
        return rels.filter { $0 != me }.map { base.appendingPathComponent($0) }
    }

    /// Arquivos que a ferramenta le: global (HOME) ou do projeto (vazio = sem config de projeto). O 1o e o que nasce se nenhum existir.
    static func configURLs(_ f: JSONSkillConfig, home: URL, project: URL?) -> [URL] {
        guard let project else { return ([f.file] + f.alts).map { home.appendingPathComponent($0) } }
        return f.project.map { ([$0] + f.projectAlts).map { project.appendingPathComponent($0) } } ?? []
    }
    /// Arquivo a editar: o unico que existe (ou o padrao). Mais de um: a ferramenta le e MESCLA todos, e mexer num so pode nao
    /// valer (o outro sobrepoe ou soma): recusa.
    static func configURL(_ f: JSONSkillConfig, home: URL, project: URL?) throws -> URL? {
        let all = configURLs(f, home: home, project: project)
        let have = all.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard have.count <= 1 else {
            throw EditError.unexpectedFormat("\(have.map(\.lastPathComponent).joined(separator: " e ")) (o \(f.name) lê e mescla os dois; deixe um só)")
        }
        return have.first ?? all.first
    }

    /// Entradas de skill nos JSON destas ferramentas. Ilegivel/JSONC NAO derruba as outras: vai em `failed` (familia -> erro),
    /// e quem chama mantem o ultimo estado lido dessa familia. `seen` = nomes e pastas que cada familia enxerga (para "orfa").
    /// `projects`: raizes de projetos aprovados; a config de projeto de cada familia (se existir) entra com `ConfigRef.project`.
    /// Projeto ilegivel tambem vai em `failed[familia]` (conservador: quem chama mantem o ultimo estado da familia inteira).
    public static func jsonRefs(home: URL, seen: [String: Set<String>], projects: [String] = []) -> (refs: [ConfigRef], failed: [String: String]) {
        var refs: [ConfigRef] = [], failed: [String: String] = [:]
        for f in jsonFamilies {
            for p in [nil] + projects.map(Optional.some) {
                for file in configURLs(f, home: home, project: p.map { URL(fileURLWithPath: $0) }) where FileManager.default.fileExists(atPath: file.path) {
                do {
                    for n in try offList(try Data(contentsOf: file), f) {
                        let r = ConfigRef(kind: .jsonOff, file: file.path, key: n, value: f.kind == .permissionDeny ? f.offValue : "disabled",
                                          orphan: !f.byPath ? !(seen[f.family]?.contains(n) ?? false)
                                              : !FileManager.default.fileExists(atPath: expand(n, home: home.path + "/")), family: f.family, project: p)
                        // mesmo nome nos dois arquivos mesclados: uma entrada POR ARQUIVO (o id inclui o arquivo); `clean` recusa ambiguo
                        if !refs.contains(where: { $0.id == r.id }) { refs.append(r) }
                    }
                } catch { failed[f.family] = (failed[f.family].map { $0 + "; " } ?? "") + (p == nil ? "\(error)" : "\(file.path): \(error)") }
                }
            }
        }
        // Copilot: `ignoredSkillsLocations` so na config do USUARIO (no repo a chave e ignorada, docs cli-config-dir-reference)
        if let f = jsonFamily(copilotFamily), case let file = home.appendingPathComponent(f.file), FileManager.default.fileExists(atPath: file.path) {
            do {
                let v = try leaf(try jsonObject(try Data(contentsOf: file), f), ["ignoredSkillsLocations"], f)
                guard v == nil || v is [String] else { throw EditError.unexpectedFormat("\(label(f)) (ignoredSkillsLocations não é lista de pastas)") }
                for d in v as? [String] ?? [] {
                    var r = ConfigRef(kind: .ignoredLocation, file: file.path, key: d, value: "pasta ignorada", orphan: false, family: f.family)
                    let l = expand(d, home: home.path + "/")
                    if l.hasPrefix("/") { r.resolved = try resolvedLocation(l) }   // ponytail: caminho relativo nao conta
                    refs.append(r)
                }
            } catch { failed[f.family] = (failed[f.family].map { $0 + "; " } ?? "") + "\(error)" }
        }
        return (refs, failed)
    }
    static let copilotFamily = "github-copilot"
    /// Copilot nao carrega a skill: TODAS as copias reais dela estao numa pasta de `ignoredSkillsLocations` ("e descendentes"), ou
    /// a pasta tem um atalho `<pasta>/<dir>` que leva a ela. Caminho com `~/` vale; os dois lados resolvidos (atalhos).
    /// ponytail: caminho relativo nao conta; "todas as copias" inclui as que so outra ferramenta ve (na duvida, mostra ligada).
    /// Sem tocar no disco (roda na main thread, por item): `keys` ja sao caminhos reais (catalogo) e as pastas vem resolvidas de `jsonRefs`.
    public static func ignoredByLocation(_ i: CatalogItem, refs: [ConfigRef]) -> Bool {
        let locs = refs.filter { $0.kind == .ignoredLocation }.compactMap(\.resolved).filter { !$0.isEmpty }
        guard !locs.isEmpty, !i.broken else { return false }
        return i.keys.allSatisfy { k in
            // a pasta ignorada pode ser a da skill, conte-la, ou ter um atalho que leva a ela
            locs.contains { r in k == r[0] || k.hasPrefix(r[0] + "/") || r.dropFirst().contains(k) }
        }
    }
    /// Pasta de `ignoredSkillsLocations` resolvida + o alvo resolvido de cada item dela. Ausente = so ela; ilegivel PROPAGA.
    static func resolvedLocation(_ l: String) throws -> [String] {
        let real = { (p: String) in URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
        let root = real(l)
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &dir), dir.boolValue else { return [root] }
        return [root] + (try FileManager.default.contentsOfDirectory(atPath: root)).map { real(root + "/" + $0) }
    }

    /// Nomes (dentre nome e pasta da skill) que esta familia desliga. Mesma ideia de `claudeOffCause`: religar tira os dois.
    /// ponytail: so nome exato; glob do OpenCode (`"x-*": "deny"`) e maiusculas (Gemini/Qwen ignoram) nao contam. Tratar se aparecer.
    /// pi: a entrada que pega a skill e o caminho COMO ELE O ACHA (sem resolver atalho, package-manager.ts): `<HOME>/<root>/<pasta>`
    /// ou o SKILL.md dela, absoluto ou com `~/`. Devolve as entradas literais (religar tira exatamente essas).
    /// ponytail: caminho relativo ao diretorio do agente e copias de projeto (`.pi/settings.json`) nao contam.
    /// `project`: so as entradas da config desse projeto (nil = so a global).
    public static func jsonOffCause(_ i: CatalogItem, family: String, refs: [ConfigRef], project: String? = nil) -> Set<String> {
        let mine = refs.filter { $0.kind == .jsonOff && $0.family == family && $0.project == project }
        guard let f = jsonFamily(family), case .excludePaths(let root) = f.kind else { return Set(mine.map(\.key)).intersection([i.name, i.dir]) }
        return Set(mine.filter { r in
            let home = String(r.file.dropLast(f.file.count)), dir = home + root + "/" + i.dir, p = expand(r.key, home: home)
            return p == dir || p == dir + "/SKILL.md"
        }.map(\.key))
    }
    static func expand(_ p: String, home: String) -> String { p.hasPrefix("~/") ? home + p.dropFirst(2) : p }
    /// O que gravar para desligar `i` nesta familia: o nome, ou (pi) o caminho absoluto da pasta como ele a acha.
    public static func offKey(_ i: CatalogItem, family f: JSONSkillConfig, home: URL) -> String {
        guard case .excludePaths(let root) = f.kind else { return i.name }
        return home.appendingPathComponent(root).appendingPathComponent(i.dir).path
    }
}
