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
    public var localHash: String? = nil // tree SHA do Git da pasta real (nil = nao calculado, vazia ou grande demais)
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
/// e registrada aqui para auditoria e reparo. Padrao desejado: global + symlink; projeto pode ser copia real.
public struct Exposure: Sendable, Equatable {
    public let path: String, skillDir: String, tool: String, scope: String, projectRoot: String?
    /// symlink: o item OU o root inteiro e um link (ex.: ~/.claude/skills -> deposito: alias, nunca "copia")
    /// real: pasta propria | copy: pasta propria, diretorio DISTINTO, mesmo nome e conteudo identico ao do deposito
    public let mode: String
    public let realPath: String?   // nil = symlink quebrado
    public var contentHash: String? = nil
    public var kind: SkillKind = .pure   // plugin x pura (substitui o hack de sufixo "-plugin" no nome da ferramenta)
    public var targetDir: String = ""    // nome da pasta do CONTEUDO (alias `codex/bar -> agents/foo` tem skillDir "bar", targetDir "foo")
}

public enum SkillScanner {
    struct Listing { let root: Root; let names: [String] }

    /// UMA listagem por root. O mesmo resultado alimenta inventario E exposicoes (sem corrida entre duas leituras do disco).
    /// `unreadable`: root que existe e nao lista, ou root `required` ausente.
    static func list(_ roots: [Root]) -> (listed: [Listing], unreadable: [Root]) {
        let fm = FileManager.default
        var listed: [Listing] = [], bad: [Root] = []
        for r in roots {
            guard fm.fileExists(atPath: r.url.path) else {
                // `fileExists` segue symlink: root que e um link QUEBRADO (disco desmontado) nao e "harness nao instalado".
                let brokenLink = (try? fm.destinationOfSymbolicLink(atPath: r.url.path)) != nil
                if r.required || brokenLink { bad.append(r) }
                continue
            }
            guard let names = try? fm.contentsOfDirectory(atPath: r.url.path) else { bad.append(r); continue }
            listed.append(Listing(root: r, names: names.sorted()))
            // `.system` (skills embutidas da ferramenta, ex.: ~/.codex/skills/.system) e um root proprio, rotulado "<tool>:system" (o ":" nunca aparece em id do catalogo).
            let sys = r.url.appendingPathComponent(".system")
            var isDir: ObjCBool = false
            if names.contains(".system"), fm.fileExists(atPath: sys.path, isDirectory: &isDir), isDir.boolValue {
                let sysRoot = Root(tool: r.tool + ":system", url: sys, kind: r.kind, scope: r.scope, projectRoot: r.projectRoot)
                if let sn = try? fm.contentsOfDirectory(atPath: sys.path) { listed.append(Listing(root: sysRoot, names: sn.sorted())) } else { bad.append(sysRoot) }
            }
        }
        return (listed, bad)
    }

    /// Resultado de UMA passada: inventario + exposicoes + roots ilegiveis. Se houver ilegiveis, `infos`/`exposures` vem
    /// VAZIOS: scan parcial nunca e aceito por engano por um chamador futuro (o app aborta o ingest).
    public struct Result: Sendable { public let infos: [SkillInfo]; public let exposures: [Exposure]; public let unreadable: [Root] }

    /// `hash`: calcula a tree SHA de cada pasta real (verificacao contra o lock e deteccao de copias). Custo proporcional ao tamanho
    /// das skills; rodar fora da main thread.
    public static func inspect(_ roots: [Root], lint: Lint = Lint(), hash: Bool = true) -> Result {
        let (listed, bad) = list(roots)
        guard bad.isEmpty else { return Result(infos: [], exposures: [], unreadable: bad) }
        let b = build(listed, lint: lint, hash: hash)
        return Result(infos: b.infos, exposures: b.exposures, unreadable: [])
    }

    // Atalhos internos (testes): listam e constroem sem checar ilegiveis.
    static func scan(_ roots: [Root], lint: Lint = Lint()) -> [SkillInfo] { build(list(roots).listed, lint: lint, hash: false).infos }
    static func exposures(_ roots: [Root]) -> [Exposure] { build(list(roots).listed, lint: Lint(), hash: false).exposures }

    /// Deduplica o INVENTARIO por caminho real (`~/.claude/skills -> ~/.agents/skills` conta uma vez; o primeiro root vence) mas
    /// registra TODA exposicao.
    static func build(_ listed: [Listing], lint: Lint, hash: Bool) -> (infos: [SkillInfo], exposures: [Exposure]) {
        let fm = FileManager.default
        var infos: [SkillInfo] = [], exposures: [Exposure] = []
        var seen = Set<String>(), hashes: [String: String?] = [:]
        func hashOf(_ real: String) -> String? {
            guard hash else { return nil }
            if let h = hashes[real] { return h }
            let h = (try? GitTree.sha(of: URL(fileURLWithPath: real))) ?? nil   // grande/ilegivel/vazia => sem hash (nunca parcial)
            hashes[real] = .some(h); return h
        }
        for l in listed {
            // O root em si e um symlink (~/.claude/skills -> deposito)? Entao tudo nele e ALIAS do destino, nao pasta propria.
            let rootIsLink = (try? l.root.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            // Dot-dirs reais (ex.: `.clawness`) SAO inventariados; so lixo conhecido e pulado (`.system` e tratado como root proprio).
            for dir in l.names where ![".git", ".system", ".DS_Store", ".Trash"].contains(dir)
                && !dir.hasPrefix(".restore-") && !dir.hasPrefix(".sm-") && !dir.hasPrefix(".tmp-") {   // sobras de staging nao sao skills
                let link = l.root.url.appendingPathComponent(dir)
                let real = link.resolvingSymlinksInPath()
                let isLink = (try? link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                let broken = isLink && !fm.fileExists(atPath: real.path)
                // Arquivo solto (README.md, marcador .bucket-*) nao e skill: so diretorios e links (que podem estar quebrados).
                var isDirTarget: ObjCBool = false
                if !isLink, !(fm.fileExists(atPath: link.path, isDirectory: &isDirTarget) && isDirTarget.boolValue) { continue }
                if isLink, !broken, !(fm.fileExists(atPath: real.path, isDirectory: &isDirTarget) && isDirTarget.boolValue) { continue }
                let h = broken ? nil : hashOf(real.path)
                let skillKind = l.root.kind ?? kind(of: real)
                exposures.append(Exposure(path: link.path, skillDir: dir, tool: l.root.tool, scope: l.root.scope, projectRoot: l.root.projectRoot,
                                          mode: (isLink || rootIsLink) ? "symlink" : "real", realPath: broken ? nil : real.path, contentHash: h, kind: skillKind,
                                          targetDir: broken ? dir : real.lastPathComponent))
                // Chave de dedupe: destino real; quebrados usam o proprio caminho (cada link quebrado e um problema distinto).
                guard seen.insert(broken ? link.path : real.path).inserted else { continue }
                var info = SkillInfo(name: dir, dirName: dir, path: link.path, realPath: broken ? nil : real.path,
                                     tool: l.root.tool, kind: l.root.kind ?? kind(of: real), description: "", bodyChars: 0, issues: [], localHash: h)
                let md: Swift.Result<String, Error>? = broken ? nil : Swift.Result { try SkillDoc.read(dir: real.path) }
                if broken {
                    info.issues.append(Issue(code: "BROKEN_LINK", severity: .bad, detail: "symlink -> \(real.path)"))
                } else if case .failure(let e as SkillDoc.Refused)? = md {
                    // Atalho para fora, FIFO, /dev/zero, gigante: nao le (vazamento/travamento), mas avisa em vez de "sem SKILL.md".
                    info.issues.append(Issue(code: "SKILL_MD_UNREADABLE", severity: .bad, detail: e.description))
                } else if case .success(let text)? = md {
                    let fm = Frontmatter.parse(text)
                    info.name = fm.fields["name"] ?? dir
                    info.description = fm.fields["description"] ?? ""
                    info.bodyChars = fm.body.count
                    info.issues += lint.check(name: info.name, dirName: dir, description: info.description)
                    // Invalida para o parser estrito do `skills`: ele PULA a skill (fica invisivel para instalar/atualizar).
                    if !fm.problems.isEmpty { info.issues.append(Issue(code: "YAML_INVALID", severity: .bad, detail: fm.problems.joined(separator: "; "))) }
                } else if fm.fileExists(atPath: real.appendingPathComponent("SKILL.md").path) {
                    // Existe mas nao leu (permissao/IO transitorio): NAO e "sem SKILL.md" (nao gravar health=bad por engano).
                    info.issues.append(Issue(code: "SKILL_MD_UNREADABLE", severity: .warn, detail: "SKILL.md existe e nao pode ser lido"))
                } else if !fm.isReadableFile(atPath: real.path) || !fm.isExecutableFile(atPath: real.path) {
                    // Pasta ilegivel (sem r/x): nao da para saber se ha SKILL.md. NAO e "sem SKILL.md" (invariante 3b: ilegivel != vazio).
                    info.issues.append(Issue(code: "SKILL_MD_UNREADABLE", severity: .warn, detail: "pasta da skill ilegivel (permissao)"))
                } else {
                    do {
                        // Balde de plugins sincronizados (ex.: ~/.agents/skills/synced): contem skills, nao e uma skill.
                        if try fm.contentsOfDirectory(atPath: real.path).contains(where: { $0.hasPrefix(".bucket-") }) {
                            info.issues.append(Issue(code: "CONTAINER", severity: .warn, detail: "balde de plugins sincronizados, nao e uma skill"))
                        } else {
                            info.issues.append(Issue(code: "NO_SKILL_MD", severity: .bad, detail: "sem SKILL.md"))
                        }
                    } catch {   // listagem falhou (IO): sem prova de que falta o SKILL.md
                        info.issues.append(Issue(code: "SKILL_MD_UNREADABLE", severity: .warn, detail: "pasta da skill nao pode ser listada: \(error.localizedDescription)"))
                    }
                }
                infos.append(info)
            }
        }
        // Copia = pasta propria (nao link) fora do deposito cujo conteudo e IDENTICO a uma skill do deposito canonico.
        // Copia = diretorio DISTINTO do deposito, MESMO nome de pasta e conteudo identico. Alias (mesmo diretorio por outro caminho)
        // ja saiu como "symlink"; o teste de realPath e uma segunda rede.
        let depotExp = exposures.filter { $0.tool == "agents" && $0.mode == "real" }
        let depotKeys = Set(depotExp.compactMap { e in e.contentHash.map { "\($0)|\(e.skillDir)" } })
        let depotDirs = Set(depotExp.compactMap(\.realPath))
        exposures = exposures.map { e in
            guard e.mode == "real", e.tool != "agents", let h = e.contentHash, let rp = e.realPath,
                  !depotDirs.contains(rp), depotKeys.contains("\(h)|\(e.skillDir)") else { return e }
            return Exposure(path: e.path, skillDir: e.skillDir, tool: e.tool, scope: e.scope, projectRoot: e.projectRoot,
                            mode: "copy", realPath: e.realPath, contentHash: h, kind: e.kind, targetDir: e.targetDir)
        }
        return (infos, exposures)
    }

    /// Roots que EXISTEM mas nao puderam ser lidos (permissao/IO), ou `required` ausentes.
    public static func unreadable(_ roots: [Root]) -> [Root] { list(roots).unreadable }

    /// Acha pastas `skills/` de plugins (ex.: ~/.claude/plugins/cache/<mkt>/<plugin>/<ver>/skills). Profundidade limitada;
    /// nao desce dentro de uma `skills/` encontrada nem em node_modules/.git.
    public static func pluginRoots(under base: URL, tool: String = "claude-code", maxDepth: Int = 7) -> [Root] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: base.path) else { return [] }  // plugins nao instalados: normal
        // Base existe mas nao lista (permissao/IO): devolve um root OBRIGATORIO que `inspect` reporta como ilegivel, em vez de
        // "nenhum plugin" (que apagaria as skills de plugin do catalogo).
        // Subpasta que a enumeracao nao consegue abrir vira um root OBRIGATORIO ilegivel (nao some em silencio do catalogo).
        var failed: [URL] = []
        guard (try? fm.contentsOfDirectory(atPath: base.path)) != nil,
              let en = fm.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants],
                                     errorHandler: { url, _ in failed.append(url); return true })
        else { return [Root(tool: tool, url: base, kind: .plugin, required: true)] }
        var roots: [Root] = []
        let baseDepth = base.pathComponents.count
        let active = ClaudePlugins(base: base)
        for case let u as URL in en {
            guard u.pathComponents.count - baseDepth <= maxDepth else { en.skipDescendants(); continue }
            let n = u.lastPathComponent
            if n == "node_modules" || n == ".git" { en.skipDescendants(); continue }
            if !active.mayContainActive(u) { en.skipDescendants(); continue }   // lixeira, fonte de loja, geracao velha, nao instalado
            if n == "skills", (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                roots.append(Root(tool: tool, url: u, kind: .plugin, required: true))
                en.skipDescendants()
            }
        }
        return roots + failed.map { Root(tool: tool, url: $0, kind: .plugin, required: true) }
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
    /// Escalar entre aspas numa unica linha. nil = nao fechou na linha. `cleanTail` = depois de fechar so ha espaco ou ` # comentario`.
    static func scanQuoted(_ s: String) -> (value: String, cleanTail: Bool, validEscapes: Bool)? {
        guard let q = s.first, q == "\"" || q == "'" else { return nil }
        let chars = Array(s.dropFirst())
        var out = "", i = 0, valid = true
        // Escapes do YAML 1.2 (so nas aspas duplas): 0 a b t TAB n v f r e espaco " / \ N _ L P, \xNN \uNNNN \UNNNNNNNN. Outro = invalido.
        let simple: [Character: String] = ["0": "\0", "a": "\u{07}", "b": "\u{08}", "t": "\t", "\t": "\t", "n": "\n", "v": "\u{0B}", "f": "\u{0C}", "r": "\r",
                                           "e": "\u{1B}", " ": " ", "\"": "\"", "/": "/", "\\": "\\", "N": "\u{85}", "_": "\u{A0}", "L": "\u{2028}", "P": "\u{2029}"]
        let hexLen: [Character: Int] = ["x": 2, "u": 4, "U": 8]
        while i < chars.count {
            let c = chars[i]
            if q == "\"", c == "\\" {
                guard i + 1 < chars.count else { valid = false; i += 1; continue }
                let n = chars[i + 1]
                if let r = simple[n] { out += r; i += 2; continue }
                if let len = hexLen[n], i + 1 + len < chars.count + 0,
                   case let hex = String(chars[(i + 2)..<min(i + 2 + len, chars.count)]), hex.count == len, let code = UInt32(hex, radix: 16), let u = Unicode.Scalar(code) {
                    out.unicodeScalars.append(u); i += 2 + len; continue
                }
                valid = false; out.append(n); i += 2; continue          // escape desconhecido ou \x/\u/\U malformado
            }
            if c == q {
                if q == "'", i + 1 < chars.count, chars[i + 1] == "'" { out.append("'"); i += 2; continue }   // '' = aspa simples literal
                let rest = String(chars[(i + 1)...])
                let t = rest.trimmingCharacters(in: .whitespaces)
                // comentario exige espaco antes do `#`; qualquer outra coisa depois das aspas e YAML invalido
                return (out, t.isEmpty || (rest.first.map { $0 == " " || $0 == "\t" } == true && t.hasPrefix("#")), valid)
            }
            out.append(c); i += 1
        }
        return nil
    }

    /// `problems`: o que um parser YAML ESTRITO (o do `skills`) rejeitaria e este parser leniente aceita. O CLI PULA a skill inteira
    /// nesse caso ("YAML parse error: Nested mappings are not allowed in compact mappings"), entao a skill fica invisivel para ele.
    public static func parse(_ text: String) -> (fields: [String: String], body: String, problems: [String]) {
        var problems: [String] = []
        var seenKeys = Set<String>()
        var openQuotes: [String: Character] = [:]
        func strictCheck(_ key: String, _ raw: String) {
            if !seenKeys.insert(key).inserted { problems.append("\(key): chave duplicada") }
            // Colecao/ancora/tag/comentario no lugar do texto: o valor deixa de ser uma string (ou fica vazio) para o parser estrito.
            if let f = raw.first, "[{".contains(f) { problems.append("\(key): valor e uma colecao YAML, nao texto"); return }
            if let f = raw.first, "&*!#".contains(f) { problems.append("\(key): valor comeca com '\(f)' (ancora, tag ou comentario)"); return }
            guard let f = raw.first, !"\"'>|".contains(f) else { return }
            if raw.contains(": ") { problems.append("\(key): valor sem aspas contem ': ' (use aspas ou '>')") }
            else if "@`%".contains(f) { problems.append("\(key): valor comeca com indicador reservado '\(f)'") }
            else if raw.hasPrefix("- ") || raw.hasPrefix("? ") { problems.append("\(key): valor comeca com indicador de bloco '\(raw.prefix(1))'") }
        }
        // BOM e CRLF (arquivos de Windows) nao podem esconder o frontmatter: ".whitespaces" nao inclui "\r".
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.hasPrefix("---") && $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return ([:], text, []) }
        var fields: [String: String] = [:]
        var key: String?
        for line in lines[1..<end] {
            // TAB na indentacao e invalido em YAML (o parser estrito do `skills` rejeita)
            if line.prefix(while: { $0 == " " || $0 == "\t" }).contains("\t") { problems.append("TAB na indentacao") }
            if let c = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") {
                key = String(line[..<c]).trimmingCharacters(in: .whitespaces)
                var v = String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces)
                strictCheck(key!, v)
                // Escalar entre aspas: le como o YAML le (escapes `\"` nas duplas, `''` nas simples, comentario ` # ...` depois de fechar).
                if let f = v.first, f == "\"" || f == "'" {
                    if let q = Self.scanQuoted(v) {
                        if !q.cleanTail { problems.append("\(key!): texto depois das aspas fechadas") }
                        if !q.validEscapes { problems.append("\(key!): escape invalido entre aspas duplas") }
                        fields[key!] = q.value; continue
                    }
                    openQuotes[key!] = f        // abriu e nao fechou nesta linha: a continuacao pode fechar; so e problema se nenhuma fechar
                }
                if v == ">" || v == "|" || v == ">-" || v == "|-" { v = "" }
                fields[key!] = v
            } else if let k = key {  // continuacao multilinha
                let add = line.trimmingCharacters(in: .whitespaces)
                fields[k] = ((fields[k] ?? "") + " " + add).trimmingCharacters(in: .whitespaces)
            }
        }
        // Valor que ABRIU com aspas e (mesmo somando as linhas de continuacao) nao fechou: o parser estrito do `skills` rejeita.
        for (k, q) in openQuotes where !(fields[k] ?? "").hasSuffix(String(q)) { problems.append("\(k): aspas abertas sem fechar") }
        return (fields, lines[(end + 1)...].joined(separator: "\n"), problems)
    }
}
