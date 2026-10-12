import Foundation

public enum SkillKind: String, Sendable { case pure, plugin }
public enum Severity: String, Sendable { case warn, bad }

public struct Issue: Equatable, Sendable {
    public let code: String, severity: Severity, detail: String
}

/// Resultado bruto de uma pasta de skill; o `Scanner` grava no SQLite.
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
public struct Root: Sendable { public let tool: String; public let url: URL; public let kind: SkillKind?
    public let scope: String; public let projectRoot: String?
    /// `kind` forca plugin/pura; nil = inferir pelo caminho.
    public init(tool: String, url: URL, kind: SkillKind? = nil, scope: String = "global", projectRoot: String? = nil) {
        self.tool = tool; self.url = url; self.kind = kind; self.scope = scope; self.projectRoot = projectRoot } }

/// Uma aparicao de skill em um caminho: o dedupe de `scan` mantem 1 conteudo, mas CADA exposicao (harness x escopo x link)
/// e registrada aqui para auditoria e reparo. Padrao desejado: global + symlink; projeto pode ser copia real ("real").
public struct Exposure: Sendable, Equatable {
    public let path: String, skillDir: String, tool: String, scope: String, projectRoot: String?
    public let mode: String        // symlink | real
    public let realPath: String?   // nil = symlink quebrado
}

public enum Scanner {
    /// Varre os roots (rodar fora da main thread). Nao toca em nada: somente leitura.
    /// Deduplica por caminho real: `~/.claude/skills -> ~/.agents/skills` conta UMA vez (o primeiro root vence).
    public static func scan(_ roots: [Root], lint: Lint = Lint()) -> [SkillInfo] {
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
                } else {
                    info.issues.append(Issue(code: "NO_SKILL_MD", severity: .bad, detail: "sem SKILL.md"))
                }
                out.append(info)
            }
        }
        return out
    }

    /// TODAS as exposicoes (sem dedupe), inclusive links quebrados e skills de escopo de projeto. Somente leitura.
    public static func exposures(_ roots: [Root]) -> [Exposure] {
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
        return roots.filter { fm.fileExists(atPath: $0.url.path) && (try? fm.contentsOfDirectory(atPath: $0.url.path)) == nil }
    }

    /// Acha pastas `skills/` de plugins (ex.: ~/.claude/plugins/cache/<mkt>/<plugin>/<ver>/skills). Profundidade limitada;
    /// nao desce dentro de uma `skills/` encontrada nem em node_modules/.git.
    public static func pluginRoots(under base: URL, tool: String = "claude-plugin", maxDepth: Int = 7) -> [Root] {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants]) else { return [] }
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
        let lines = text.components(separatedBy: "\n")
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
