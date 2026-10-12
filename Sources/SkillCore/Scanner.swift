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
public struct Root: Sendable { public let tool: String; public let url: URL
    public init(tool: String, url: URL) { self.tool = tool; self.url = url } }

public enum Scanner {
    /// Varre os roots (rodar fora da main thread). Nao toca em nada: somente leitura.
    public static func scan(_ roots: [Root], lint: Lint = Lint()) -> [SkillInfo] {
        let fm = FileManager.default
        var out: [SkillInfo] = []
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root.url.path) else { continue }
            for dir in names.sorted() where !dir.hasPrefix(".") {
                let link = root.url.appendingPathComponent(dir)
                let real = link.resolvingSymlinksInPath()
                let isLink = (try? link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                let broken = isLink && !fm.fileExists(atPath: real.path)
                var info = SkillInfo(name: dir, dirName: dir, path: link.path, realPath: broken ? nil : real.path,
                                     tool: root.tool, kind: kind(of: real), description: "", bodyChars: 0, issues: [])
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
