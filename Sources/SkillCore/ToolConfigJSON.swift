import Foundation

/// Ferramentas que desligam UMA skill pelo NOME num settings JSON (pesquisa em `docs/tool-skill-configs.md`).
/// Uma tabela so: arquivo (relativo ao HOME), caminho da chave e o formato do valor.
/// - `.nameArray`: lista de nomes desligados (`["a", "b"]`).
/// - `.permissionDeny`: objeto nome -> permissao; desligada = `"deny"`. Religar tira SO essa chave (as outras entradas ficam).
/// JSON com comentario/virgula sobrando (JSONC) e RECUSADO: o app nunca regrava um arquivo que nao entende por inteiro.
public struct JSONSkillConfig: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case nameArray, permissionDeny }
    public let family: String     // id do catalogo (HarnessCatalogData) = familia de config
    public let name: String       // nome para a interface
    public let file: String       // relativo ao HOME
    public let path: [String]     // chaves ate o valor
    public let kind: Kind
}

extension ToolConfig {
    public static let jsonFamilies: [JSONSkillConfig] = [
        .init(family: "gemini-cli", name: "Gemini CLI", file: ".gemini/settings.json", path: ["skills", "disabled"], kind: .nameArray),
        .init(family: "qwen-code", name: "Qwen Code", file: ".qwen/settings.json", path: ["skills", "disabled"], kind: .nameArray),
        .init(family: "droid", name: "Droid", file: ".factory/settings.json", path: ["disabledSkills"], kind: .nameArray),
        .init(family: "github-copilot", name: "Copilot CLI", file: ".copilot/settings.json", path: ["disabledSkills"], kind: .nameArray),
        .init(family: "crush", name: "Crush", file: ".config/crush/crush.json", path: ["options", "disabled_skills"], kind: .nameArray),
        .init(family: "opencode", name: "OpenCode", file: ".config/opencode/opencode.json", path: ["permission", "skill"], kind: .permissionDeny),
    ]
    public static func jsonFamily(_ family: String) -> JSONSkillConfig? { jsonFamilies.first { $0.family == family } }

    static func label(_ f: JSONSkillConfig) -> String { "\(f.file) do \(f.name)" }

    /// Objeto JSON estrito ou erro claro (nunca "vazio" por engano).
    static func jsonObject(_ data: Data, _ f: JSONSkillConfig) throws -> [String: Any] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EditError.unexpectedFormat("\(label(f)) (não é JSON estrito: comentários ou vírgula sobrando?)")
        }
        return o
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
        case .nameArray:
            guard let a = v as? [String] else { throw EditError.unexpectedFormat("\(label(f)) (\(f.path.joined(separator: ".")) não é lista de nomes)") }
            return a
        case .permissionDeny:
            guard let d = v as? [String: Any] else { throw EditError.unexpectedFormat("\(label(f)) (\(f.path.joined(separator: ".")) não é objeto)") }
            return d.filter { ($0.value as? String) == "deny" }.keys.sorted()
        }
    }

    /// Conteudo novo do arquivo (`old == nil`: arquivo ainda nao existe). Nada muda = devolve `old` intacto.
    /// Conferido relendo: tudo menos o campo-alvo continua semanticamente igual ao antigo.
    public static func editJSONOff(_ old: Data?, names: Set<String>, off: Bool, family f: JSONSkillConfig) throws -> Data {
        let root = try old.map { try jsonObject($0, f) } ?? [:]
        let p = f.path[...]
        let cur = try leaf(root, p, f)
        _ = try offNames(cur, f)   // formato do campo conferido antes de mexer
        let new: Any
        switch f.kind {
        case .nameArray:
            let a = Set(cur as? [String] ?? [])
            new = (off ? a.union(names) : a.subtracting(names)).sorted()
        case .permissionDeny:
            var d = cur as? [String: Any] ?? [:]
            for n in names { if off { d[n] = "deny" } else if (d[n] as? String) == "deny" { d[n] = nil } }
            new = d
        }
        let out = try setting(root, p, new, f)
        if let old, (out as NSDictionary).isEqual(to: root) { return old }
        var data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        // conferencia: relido, e sem o campo-alvo, e igual ao antigo sem o campo-alvo
        let back = try jsonObject(data, f)
        guard (try setting(back, p, cur, f) as NSDictionary).isEqual(to: try setting(root, p, cur, f)),
              let got = try leaf(back, p, f) as? NSObject, got.isEqual(new) else { throw EditError.verifyFailed(label(f)) }
        return data
    }

    /// Desliga/religa skills SO nesta ferramenta, pelo nome, com backup. Arquivo ausente: desligar cria (atomico, sem sobrescrever);
    /// religar nao tem o que fazer.
    public static func setJSONOff(_ names: Set<String>, off: Bool, family f: JSONSkillConfig, home: URL, backup: Backup) throws {
        guard !names.isEmpty else { return }
        let file = home.appendingPathComponent(f.file)
        guard FileManager.default.fileExists(atPath: file.path) else {
            if off { try Backup.createNew(file, try editJSONOff(nil, names: names, off: true, family: f)) }
            return
        }
        try backup.safeEdit(file, reason: "\(f.family)-\(off ? "off" : "on")") { old in try editJSONOff(old, names: names, off: off, family: f) }
    }

    /// Entradas de skill nos JSON destas ferramentas. Ilegivel/JSONC NAO derruba as outras: vai em `failed` (familia -> erro),
    /// e quem chama mantem o ultimo estado lido dessa familia. `seen` = nomes e pastas que cada familia enxerga (para "orfa").
    public static func jsonRefs(home: URL, seen: [String: Set<String>]) -> (refs: [ConfigRef], failed: [String: String]) {
        var refs: [ConfigRef] = [], failed: [String: String] = [:]
        for f in jsonFamilies {
            let file = home.appendingPathComponent(f.file)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            do {
                for n in try offNames(try leaf(try jsonObject(try Data(contentsOf: file), f), f.path[...], f), f) {
                    refs.append(ConfigRef(kind: .jsonOff, file: file.path, key: n, value: f.kind == .nameArray ? "disabled" : "deny",
                                          orphan: !(seen[f.family]?.contains(n) ?? false), family: f.family))
                }
            } catch { failed[f.family] = "\(error)" }
        }
        return (refs, failed)
    }

    /// Nomes (dentre nome e pasta da skill) que esta familia desliga. Mesma ideia de `claudeOffCause`: religar tira os dois.
    /// ponytail: so nome exato; glob do OpenCode (`"x-*": "deny"`) e maiusculas (Gemini/Qwen ignoram) nao contam. Tratar se aparecer.
    public static func jsonOffCause(_ i: CatalogItem, family: String, refs: [ConfigRef]) -> Set<String> {
        Set(refs.filter { $0.kind == .jsonOff && $0.family == family }.map(\.key)).intersection([i.name, i.dir])
    }
}
