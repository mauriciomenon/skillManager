import Foundation

public enum SkillKind: String, Sendable { case pure, plugin }
public enum Severity: String, Sendable { case warn, bad }

public struct Issue: Equatable, Sendable {
    public let code: String, severity: Severity, detail: String
}

/// Resultado bruto de uma pasta de skill; o `SkillScanner` grava no SQLite.
public struct SkillInfo: Sendable {
    public var name: String            // nome do frontmatter (ou da pasta se ausente)
    public var dirName: String
    public var path: String
    public var realPath: String?       // nil = symlink quebrado
    public var tool: String
    public var kind: SkillKind
    public var description: String
    public var bodyChars: Int
    public var issues: [Issue]
}

/// Um local onde skills moram. `tool` = rotulo exibido ("claude", "codex", "agents").
/// `scope`: "global" (~/.<tool>/skills) ou "project" (<projeto>/.<tool>/skills, com `projectRoot`).
/// `required`: root cuja AUSENCIA e erro (ex.: o deposito canonico `~/.agents/skills`). Sem ele, um deposito renomeado/desmontado
/// pareceria "harness nao instalado" e o scan parcial substituiria o catalogo (o incidente em miniatura).
public struct Root: Sendable { public let tool: String; public let url: URL; public let kind: SkillKind?
    public let scope: String; public let projectRoot: String?; public let required: Bool
    /// `kind` forca plugin/pura; nil = inferir pelo caminho.
    public init(tool: String, url: URL, kind: SkillKind? = nil, scope: String = "global", projectRoot: String? = nil, required: Bool = false) {
        self.tool = tool; self.url = url; self.kind = kind; self.scope = scope; self.projectRoot = projectRoot; self.required = required } }

/// Uma aparicao de skill em um caminho: o dedupe de `scan` mantem 1 conteudo, mas CADA exposicao (harness x escopo x link)
/// e registrada aqui para auditoria e reparo. Padrao desejado: global + symlink; projeto pode ser copia real ("real").
public struct Exposure: Sendable, Equatable {
    public let path: String, skillDir: String, tool: String, scope: String, projectRoot: String?
    public let mode: String        // symlink | real
    public let realPath: String?   // nil = symlink quebrado
}

public enum SkillScanner {
    /// Varre os roots (rodar fora da main thread). Nao toca em nada: somente leitura.
    /// Deduplica por caminho real: `~/.claude/skills -> ~/.agents/skills` conta UMA vez (o primeiro root vence).
    static func scan(_ roots: [Root], lint: Lint = Lint()) -> [SkillInfo] {
        let fm = FileManager.default
        var out: [SkillInfo] = []
        var seen = Set<String>()
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root.url.path) else { continue }
            for dir in names.sorted() where !dir.hasPrefix(".") {
                let link = root.url.appendingPathComponent(dir)
                let real = link.resolvingSymlinksInPath()
                let isLink = (try? link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                let broken = isLink && !fm.fileExists(atPath: real.path)
                // Chave de dedupe: destino real; quebrados usam o proprio caminho (cada link quebrado e um problema distinto).
                guard seen.insert(broken ? link.path : real.path).inserted else { continue }
                var info = SkillInfo(name: dir, dirName: dir, path: link.path, realPath: broken ? nil : real.path,
                                     tool: root.tool, kind: root.kind ?? kind(of: real), description: "", bodyChars: 0, issues: [])
                if broken {
                    info.issues.append(Issue(code: "BROKEN_LINK", severity: .bad, detail: "symlink -> \(real.path)"))
                } else if let text = try? String(contentsOf: real.appendingPathComponent("SKILL.md"), encoding: .utf8) {
                    let fm = Frontmatter.parse(text)
                    info.name = fm.fields["name"] ?? dir
                    info.description = fm.fields["description"] ?? ""
                    info.bodyChars = fm.body.count
                    info.issues += lint.check(name: info.name, dirName: dir, description: info.description)
                } else if fm.fileExists(atPath: real.appendingPathComponent("SKILL.md").path) {
                    // Existe mas nao leu (permissao/IO transitorio): NAO e "sem SKILL.md" (nao gravar health=bad por engano).
                    info.issues.append(Issue(code: "SKILL_MD_UNREADABLE", severity: .warn, detail: "SKILL.md existe e nao pode ser lido"))
                } else {
                    info.issues.append(Issue(code: "NO_SKILL_MD", severity: .bad, detail: "sem SKILL.md"))
                }
                out.append(info)
            }
        }
        return out
    }

    /// Resultado de UMA passada: inventario + exposicoes + roots ilegiveis. Se houver ilegiveis, `infos`/`exposures` vem
    /// VAZIOS: scan parcial nunca e aceito por engano por um chamador futuro (o app aborta o ingest).
    public struct Result: Sendable { public let infos: [SkillInfo]; public let exposures: [Exposure]; public let unreadable: [Root] }

    public static func inspect(_ roots: [Root], lint: Lint = Lint()) -> Result {
        let bad = unreadable(roots)
        guard bad.isEmpty else { return Result(infos: [], exposures: [], unreadable: bad) }
        return Result(infos: scan(roots, lint: lint), exposures: exposures(roots), unreadable: [])
    }

    /// TODAS as exposicoes (sem dedupe), inclusive links quebrados e skills de escopo de projeto. Somente leitura.
    static func exposures(_ roots: [Root]) -> [Exposure] {
        let fm = FileManager.default
        var out: [Exposure] = []
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root.url.path) else { continue }
            for dir in names.sorted() where !dir.hasPrefix(".") {
                let link = root.url.appendingPathComponent(dir)
                let real = link.resolvingSymlinksInPath()
                let isLink = (try? link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                let broken = isLink && !fm.fileExists(atPath: real.path)
                out.append(Exposure(path: link.path, skillDir: dir, tool: root.tool, scope: root.scope, projectRoot: root.projectRoot,
                                    mode: isLink ? "symlink" : "real", realPath: broken ? nil : real.path))
            }
        }
        return out
    }

    /// Roots que EXISTEM mas nao puderam ser lidos (permissao/IO). Root ausente e normal e nao conta.
    /// O chamador deve recusar substituir o inventario quando esta lista nao for vazia.
    public static func unreadable(_ roots: [Root]) -> [Root] {
        let fm = FileManager.default
        return roots.filter {
            guard fm.fileExists(atPath: $0.url.path) else { return $0.required }
            return (try? fm.contentsOfDirectory(atPath: $0.url.path)) == nil
        }
    }

    /// Acha pastas `skills/` de plugins (ex.: ~/.claude/plugins/cache/<mkt>/<plugin>/<ver>/skills). Profundidade limitada;
    /// nao desce dentro de uma `skills/` encontrada nem em node_modules/.git.
    public static func pluginRoots(under base: URL, tool: String = "claude-plugin", maxDepth: Int = 7) -> [Root] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: base.path) else { return [] }  // plugins nao instalados: normal
        // Base existe mas nao lista (permissao/IO): devolve um root OBRIGATORIO que `inspect` reporta como ilegivel, em vez de
        // "nenhum plugin" (que apagaria as skills de plugin do catalogo).
        guard (try? fm.contentsOfDirectory(atPath: base.path)) != nil,
              let en = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants])
        else { return [Root(tool: tool, url: base, kind: .plugin, required: true)] }
        var roots: [Root] = []
        let baseDepth = base.pathComponents.count
        for case let u as URL in en {
            guard u.pathComponents.count - baseDepth <= maxDepth else { en.skipDescendants(); continue }
            let n = u.lastPathComponent
            if n == "node_modules" || n == ".git" { en.skipDescendants(); continue }
            if n == "skills", (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                roots.append(Root(tool: tool, url: u, kind: .plugin))
                en.skipDescendants()
            }
        }
        return roots
    }

    /// Plugin = vive dentro de um pacote com `.claude-plugin/plugin.json` (ate 5 niveis acima).
    /// Skill "pura" = pasta avulsa instalada via `npx skills` ou criada a mao.
    static func kind(of dir: URL) -> SkillKind {
        var d = dir
        for _ in 0..<5 {
            d = d.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: d.appendingPathComponent(".claude-plugin/plugin.json").path) { return .plugin }
        }
        return dir.path.contains("/plugins/") ? .plugin : .pure
    }
}

/// Parser minimo de frontmatter YAML (`key: value`, `>`/`|` multilinha, aspas). Suficiente para SKILL.md.
public enum Frontmatter {
    public static func parse(_ text: String) -> (fields: [String: String], body: String) {
        // BOM e CRLF (arquivos de Windows) nao podem esconder o frontmatter: ".whitespaces" nao inclui "\r".
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return ([:], text) }
        var fields: [String: String] = [:]
        var key: String?
        for line in lines[1..<end] {
            if let c = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") {
                key = String(line[..<c]).trimmingCharacters(in: .whitespaces)
                var v = String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces)
                if v == ">" || v == "|" || v == ">-" || v == "|-" { v = "" }
                if v.count >= 2, (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
                    v = String(v.dropFirst().dropLast())
                }
                fields[key!] = v
            } else if let k = key {  // continuacao multilinha
                let add = line.trimmingCharacters(in: .whitespaces)
                fields[k] = ((fields[k] ?? "") + " " + add).trimmingCharacters(in: .whitespaces)
            }
        }
        return (fields, lines[(end + 1)...].joined(separator: "\n"))
    }
}
