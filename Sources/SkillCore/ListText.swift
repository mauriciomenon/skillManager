import Foundation

/// Leitor MINIMO de YAML (e TOML, em `ListText+TOML`) para UMA lista de nomes de skill (Hermes, omp, Mistral Vibe). Guarda onde
/// (bytes) fica cada item para editar SO as linhas necessarias; o resto do arquivo fica byte a byte igual.
/// Qualquer coisa ambigua e erro (quem chama recusa e nao grava): tab no recuo, ancora/alias/tag, varios documentos, chave
/// repetida, pai que nao e mapa em bloco, valor que nao e lista simples de strings.
struct ListText {
    struct Unreadable: Error { let why: String }
    let b: [UInt8]
    let yaml: Bool
    /// Chaves vistas (raiz e, no YAML, `pai.filho`): a conferencia exige que so as da lista mudem.
    var keys: [String] = []
    var items: [String]? = nil          // nil = lista ausente
    var flow: JSONText.Node? = nil      // lista `[...]`
    var block: [Range<Int>] = []        // linhas `- x` (com a quebra de linha)
    var blockIndent: [UInt8] = []
    var colonEnd = 0                    // logo depois do `:` da chave da lista (YAML em bloco)
    var insertAt = 0                    // onde entra o proximo item, ou o que falta (pai/chave)
    var pre: [UInt8] = [], post: [UInt8] = []   // o que falta, em volta do primeiro item

    static func bad(_ why: String) -> Unreadable { Unreadable(why: why) }
    static let space: UInt8 = 0x20, tab: UInt8 = 0x09, nl: UInt8 = 0x0A, cr: UInt8 = 0x0D

    /// Proximo passo de edicao (nil = pronto): cria o que falta com o primeiro nome, ou poe/tira UM item.
    func step(names: Set<String>, off: Bool) -> [UInt8]? {
        let lit = yaml ? Self.yamlLiteral : ToolConfig.jsonLiteral
        func put(_ p: Int, _ s: [UInt8]) -> [UInt8] {
            var o = b
            o.replaceSubrange(p..<p, with: (p == b.count && !b.isEmpty && b.last != Self.nl ? [Self.nl] : []) + s)
            return o
        }
        guard let items else {
            guard off, let n = names.sorted().first else { return nil }
            return put(insertAt, pre + lit(n) + post)
        }
        if off {
            guard let add = names.subtracting(items).sorted().first else { return nil }
            if let flow { return JSONText(raw: b, list: flow).inserting(lit(add), into: flow, multiIfEmpty: false) }
            return put(insertAt, blockIndent + Array("- ".utf8) + lit(add) + [Self.nl])
        }
        guard let k = items.firstIndex(where: names.contains) else { return nil }
        if let flow { return JSONText(raw: b, list: flow).removing(k, from: flow) }
        var o = b
        o.removeSubrange(block[k])
        // lista em bloco vazia vira `[]` (sem item a chave seria null, e nem toda ferramenta aceita null)
        if block.count == 1 { o.replaceSubrange(colonEnd..<colonEnd, with: Array(" []".utf8)) }
        return o
    }

    /// Nome em YAML: simples quando nao pode virar outro tipo; senao entre aspas duplas (string JSON e YAML valido).
    static func yamlLiteral(_ s: String) -> [UInt8] {
        let special: Set<String> = ["true", "false", "yes", "no", "on", "off", "y", "n", "null", "~"]
        let plain = s.range(of: #"^[A-Za-z_][A-Za-z0-9_.\-/]*$"#, options: .regularExpression) != nil && !special.contains(s.lowercased())
        return plain ? Array(s.utf8) : ToolConfig.jsonLiteral(s)
    }

    // MARK: YAML (subconjunto: mapa em bloco na raiz; `pai:` mapa em bloco; `pai.chave` lista em bloco ou `[a, b]` numa linha)
    static func yaml(_ b: [UInt8], parent: String, key: String) throws -> ListText {
        var t = ListText(b: b, yaml: true)
        guard !b.contains(cr) else { throw bad("quebra de linha \\r") }
        var started = false, inParent = false, parentSeen = false, scalarIndent: Int?, kidIndent: Int?, kid: String?, openQ: UInt8 = 0
        var tops = Set<String>(), kids = Set<String>(), parentEnd = 0
        var s = b.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while s < b.count {
            var e = s
            while e < b.count && b[e] != nl { e += 1 }
            let next = min(e + 1, b.count)
            defer { s = next }
            var ind = s
            while ind < e && b[ind] == space { ind += 1 }
            // Texto de string entre aspas de varias linhas ou de `|`/`>`: nada ali e chave, item ou comentario. O fim do pai
            // avanca por cima (inserir nunca cai entre `custom: |` e o texto dele).
            if openQ != 0 {
                if inParent { parentEnd = next }
                guard let close = closeQuote(b, s, e, openQ) else { continue }
                openQ = 0
                guard contentEnd(b, close, e) == close else { throw bad("algo depois de string de várias linhas") }
                continue
            }
            if let si = scalarIndent {
                if b[s..<e].allSatisfy({ $0 == space || $0 == tab }) || ind - s > si { if inParent { parentEnd = next }; continue }
                scalarIndent = nil
            }
            let end = contentEnd(b, ind, e)
            if ind == end { continue }                                   // vazia ou so comentario
            let indent = ind - s
            if b[ind] == tab { throw bad("tab no recuo") }
            let tail = try lineTail(b, ind, e)
            openQ = tail.openQuote
            if let n = tail.blockNode { scalarIndent = n - s }
            let c = Array(b[ind..<end])
            if c.first == UInt8(ascii: "%") { throw bad("diretiva YAML") }
            if c.starts(with: Array("---".utf8)) || c.starts(with: Array("...".utf8)) {
                guard c.count == 3, !started, c[0] == UInt8(ascii: "-") else { throw bad("vários documentos") }
                started = true
                continue
            }
            started = true
            if indent == 0 { inParent = false }
            guard indent == 0 || inParent else { continue }               // por dentro de outras chaves: nao interessa
            if inParent { parentEnd = next }
            let isItem = c[0] == UInt8(ascii: "-") && (c.count == 1 || c[1] == space)
            if indent == 0 && (isItem || "[{".utf8.contains(c[0])) { throw bad("raiz não é mapa em bloco") }
            if indent > 0, kidIndent == nil { kidIndent = indent }
            if indent > 0, indent < kidIndent! { throw bad("recuo inconsistente em \(parent)") }
            if indent == 0 || (indent == kidIndent && !isItem) {
                guard let kv = try keyValue(b, ind, end) else { throw bad(indent == 0 ? "raiz não é mapa" : "\(parent) não é mapa") }
                if indent == 0 {
                    guard tops.insert(kv.key).inserted else { throw bad("\(kv.key) repetida") }
                    t.keys.append(kv.key)
                    if kv.key == parent {
                        guard kv.v.isEmpty else { throw bad("\(parent) não é mapa em bloco") }
                        inParent = true; parentSeen = true; parentEnd = next
                    }
                    continue
                }
                guard kids.insert(kv.key).inserted else { throw bad("\(parent).\(kv.key) repetida") }
                t.keys.append(parent + "." + kv.key)
                kid = kv.key
                guard kv.key == key else { continue }
                t.colonEnd = kv.colon + 1; t.insertAt = next; t.items = []; t.blockIndent = Array(b[s..<ind])
                if kv.v.isEmpty { continue }
                guard b[kv.v.lowerBound] == UInt8(ascii: "[") else { throw bad("\(parent).\(key) não é lista") }
                let n = try flowList(b, at: kv.v.lowerBound, limit: end, yaml: true)
                guard n.end == end else { throw bad("\(parent).\(key) não é lista simples") }
                t.flow = n
                t.items = n.items.map { $0.value.scalar as? String ?? "" }
                continue
            }
            guard kid != nil else { throw bad("\(parent) não é mapa") }
            guard kid == key else {                                       // item ou linha de outra chave do pai
                if isItem, c.count > 2, "&*!".utf8.contains(c[2]) { throw bad("âncora, alias ou tag em \(parent)") }
                continue
            }
            guard t.flow == nil, isItem else { throw bad("\(parent).\(key) em formato que o app não entende") }
            if t.block.isEmpty { t.blockIndent = Array(b[s..<ind]) } else if t.blockIndent.count != indent { throw bad("recuo inconsistente em \(parent).\(key)") }
            var v = ind + 1
            while v < end && b[v] == space { v += 1 }
            let (val, ve) = try scalar(b, v, end, flow: false, yaml: true)
            guard ve == end else { throw bad("item de \(parent).\(key) não é um nome") }
            t.items!.append(val); t.block.append(s..<next); t.insertAt = next
        }
        if openQ != 0 { throw bad("aspas sem fechar") }
        // `pai:` sem valor nem filhos (null): a lista falta; nasce logo abaixo dele (`pai: null`/`~`/escalar continua recusado acima)
        if parentSeen && kidIndent == nil { kidIndent = 2 }
        if t.items == nil {
            if parentSeen {
                let ki = [UInt8](repeating: space, count: kidIndent!)
                t.insertAt = parentEnd; t.pre = ki + Array("\(key):\n".utf8) + ki + Array("- ".utf8)
            } else {
                t.insertAt = b.count; t.pre = Array("\(parent):\n  \(key):\n  - ".utf8)
            }
            t.post = [nl]
        }
        return t
    }

    /// Fim do conteudo da linha: antes do `# comentario` (fora de aspas) e sem espaco no fim.
    static func contentEnd(_ b: [UInt8], _ s: Int, _ e: Int) -> Int {
        var i = s, q: UInt8 = 0
        while i < e {
            let c = b[i]
            if q == UInt8(ascii: "\"") { if c == 0x5C { i += 1 } else if c == q { q = 0 } }
            else if q == UInt8(ascii: "'") { if c == q { if i + 1 < e && b[i + 1] == q { i += 1 } else { q = 0 } } }
            else if c == 0x23 && (i == s || b[i - 1] == space || b[i - 1] == tab) { break }
            else if (c == UInt8(ascii: "\"") || c == UInt8(ascii: "'")) && (i == s || " \t[{,:-".utf8.contains(b[i - 1])) { q = c }
            i += 1
        }
        var end = min(i, e)
        while end > s && (b[end - 1] == space || b[end - 1] == tab) { end -= 1 }
        return end
    }

    /// Como a linha `ind..<e` TERMINA: aspas ainda abertas (string de varias linhas continua) e/ou cabecalho de bloco `|`/`>`
    /// (`blockNode` = coluna do no dono: a chave, ou o `-` do item; o texto e o que vier mais recuado). Aspas so abrem onde
    /// comeca um valor (inicio, depois de `- `, `: `, `[`, `{`, `,`); no meio de um valor simples sao texto. Inseguro: erro.
    static func lineTail(_ b: [UInt8], _ ind: Int, _ e: Int) throws -> (openQuote: UInt8, blockNode: Int?) {
        let dq = UInt8(ascii: "\""), sq = UInt8(ascii: "'")
        var i = ind, q: UInt8 = 0, start = true, node = ind, colon = false, depth = 0
        func spaceAfter(_ k: Int) -> Bool { k + 1 == e || b[k + 1] == space || b[k + 1] == tab }
        while i < e {
            let ch = b[i]
            if q == dq { if ch == 0x5C { i += 2; continue }; if ch == q { q = 0 }; i += 1; continue }
            if q == sq { if ch == q { if i + 1 < e && b[i + 1] == q { i += 2; continue }; q = 0 }; i += 1; continue }
            if ch == space || ch == tab { i += 1; continue }
            if ch == 0x23 && (i == ind || b[i - 1] == space || b[i - 1] == tab) { break }
            if start && depth == 0 && (ch == UInt8(ascii: "|") || ch == UInt8(ascii: ">")) {
                var j = i + 1
                while j < e, j - i <= 2, "-+123456789".utf8.contains(b[j]) { j += 1 }
                guard contentEnd(b, j, e) == j else { throw bad("cabeçalho de bloco | ou > que o app não entende") }
                return (0, node)
            }
            if start && (ch == dq || ch == sq) { if !colon && depth == 0 { node = i }; q = ch; start = false; i += 1; continue }
            if start && depth == 0 && (ch == UInt8(ascii: "-") || ch == UInt8(ascii: "?")) && spaceAfter(i) { node = i; i += 1; continue }
            if ch == UInt8(ascii: ":") && (spaceAfter(i) || depth > 0) { colon = true; start = true; i += 1; continue }
            if ch == UInt8(ascii: "[") || ch == UInt8(ascii: "{") { if start { depth += 1 }; i += 1; continue }
            if depth > 0 && (ch == UInt8(ascii: ",") || ch == UInt8(ascii: "]") || ch == UInt8(ascii: "}")) {
                if ch != UInt8(ascii: ",") { depth -= 1 }
                start = ch == UInt8(ascii: ","); i += 1; continue
            }
            if start && !colon && depth == 0 { node = i }
            start = false; i += 1
        }
        return (q, nil)
    }

    /// Fim (logo depois) das aspas que fecham uma string de varias linhas nesta linha; nil = continua aberta.
    static func closeQuote(_ b: [UInt8], _ s: Int, _ e: Int, _ q: UInt8) -> Int? {
        var i = s
        while i < e {
            if q == UInt8(ascii: "\"") && b[i] == 0x5C { i += 2; continue }
            if b[i] == q { if q == UInt8(ascii: "'") && i + 1 < e && b[i + 1] == q { i += 2; continue }; return i + 1 }
            i += 1
        }
        return nil
    }

    /// `chave: valor` (valor sem espacos nas pontas). nil = a linha nao e chave. Ancora/alias/tag, chave complexa e `<<` recusam.
    static func keyValue(_ b: [UInt8], _ s: Int, _ e: Int) throws -> (key: String, colon: Int, v: Range<Int>)? {
        guard !"?&*!".utf8.contains(b[s]) else { throw bad("chave YAML que o app não entende") }
        var key: String, i: Int
        if b[s] == UInt8(ascii: "\"") || b[s] == UInt8(ascii: "'") {
            let (k, ke) = try scalar(b, s, e, flow: false, yaml: true)
            key = k; i = ke
            while i < e && b[i] == space { i += 1 }
            // YAML aceita espaco OU tab depois do ":" (`model:\tx` e valido; antes o arquivo inteiro era recusado -- caca de 15/10)
            guard i < e, b[i] == UInt8(ascii: ":"), i + 1 == e || b[i + 1] == space || b[i + 1] == UInt8(ascii: "\t") else { return nil }
        } else {
            i = s
            while i < e && !(b[i] == UInt8(ascii: ":") && (i + 1 == e || b[i + 1] == space || b[i + 1] == UInt8(ascii: "\t"))) { i += 1 }
            guard i < e else { return nil }
            key = String(decoding: b[s..<i], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        }
        guard key != "<<" else { throw bad("chave de mescla <<") }
        var v = i + 1
        while v < e && b[v] == space { v += 1 }
        if v < e, "&*!".utf8.contains(b[v]) { throw bad("âncora, alias ou tag") }
        return (key, i, v..<e)
    }

    /// Um nome: entre aspas (duplas com escapes; simples com `''`) ou simples (so YAML). Devolve o valor e o fim.
    static func scalar(_ b: [UInt8], _ i: Int, _ limit: Int, flow: Bool, yaml: Bool) throws -> (String, Int) {
        guard i < limit else { throw bad("valor ausente") }
        let c = b[i]
        if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") {
            if i + 2 < limit && b[i + 1] == c && b[i + 2] == c { throw bad("string de várias linhas") }
            var j = i + 1
            while j < limit {
                if c == UInt8(ascii: "\"") && b[j] == 0x5C { j += 2; continue }
                if b[j] == c { if yaml && c == UInt8(ascii: "'") && j + 1 < limit && b[j + 1] == c { j += 2; continue }; break }
                j += 1
            }
            guard j < limit else { throw bad("aspas sem fechar") }
            if c == UInt8(ascii: "'") {
                let raw = String(decoding: b[(i + 1)..<j], as: UTF8.self)
                return (yaml ? raw.replacingOccurrences(of: "''", with: "'") : raw, j + 1)
            }
            guard let s = try? JSONSerialization.jsonObject(with: Data(b[i...j]), options: .fragmentsAllowed) as? String else { throw bad("escape que o app não entende") }
            return (s, j + 1)
        }
        guard yaml, !"&*!{[]|>@`%,#".utf8.contains(c), !("-?:".utf8.contains(c) && (i + 1 == limit || b[i + 1] == space)) else {
            throw bad("valor que não é um nome simples")
        }
        var j = i
        while j < limit && !(flow && (b[j] == UInt8(ascii: ",") || b[j] == UInt8(ascii: "]"))) { j += 1 }
        while j > i && b[j - 1] == space { j -= 1 }
        let s = String(decoding: b[i..<j], as: UTF8.self)
        guard !s.contains(": "), !s.hasSuffix(":") else { throw bad("item que é mapa") }
        return (s, j)
    }

    /// Lista `[a, "b"]` com a posicao de cada item (no formato do `JSONText`, para reaproveitar inserir/tirar).
    /// TOML: pode ocupar varias linhas e ter `# comentario`. YAML: uma linha so (`limit` = fim do conteudo dela).
    static func flowList(_ b: [UInt8], at open: Int, limit: Int, yaml: Bool) throws -> JSONText.Node {
        var n = JSONText.Node()
        n.start = open; n.open = JSONText.arrayOpen
        var i = open + 1
        func skip() {
            while i < limit {
                if [space, tab, nl, cr].contains(b[i]) { i += 1 }
                else if !yaml && b[i] == 0x23 { while i < limit && b[i] != nl { i += 1 } }
                else { break }
            }
        }
        while true {
            skip()
            guard i < limit else { throw bad("lista sem fechar") }
            if b[i] == UInt8(ascii: "]") { break }
            let s = i
            let (v, e) = try scalar(b, i, limit, flow: true, yaml: yaml)
            i = e
            var item = JSONText.Node()
            item.start = s; item.end = e; item.scalar = v
            skip()
            guard i < limit else { throw bad("lista sem fechar") }
            var comma: Int?
            if b[i] == UInt8(ascii: ",") { comma = i; i += 1 } else if b[i] != UInt8(ascii: "]") { throw bad("lista que não é só de nomes") }
            n.items.append(.init(key: nil, start: s, value: item, comma: comma))
        }
        n.end = i + 1
        return n
    }
}

extension ListText {
    // MARK: TOML (so a chave de RAIZ `key = [strings]`; o resto do arquivo e so pulado, respeitando strings e listas)
    static func toml(_ b: [UInt8], key: String) throws -> ListText {
        var t = ListText(b: b, yaml: false)
        var i = b.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0, inTable = false, firstHeader: Int?, lastTop: Int?
        while i < b.count {
            let ls = i
            while i < b.count && (b[i] == space || b[i] == tab) { i += 1 }
            guard i < b.count else { break }
            if b[i] == nl || b[i] == cr { i += 1; continue }
            if b[i] == 0x23 || b[i] == UInt8(ascii: "[") {                // comentario ou [tabela]
                if b[i] != 0x23 {
                    let h = String(decoding: b[i..<lineEnd(b, i)], as: UTF8.self)
                    // `[disabled_skills]` / `["disabled_skills".x]`: a chave e tabela, nao lista
                    let name = (h.split(separator: "]").first ?? "").filter { !"[\"' \t".contains($0) }
                    if h.contains("\\") || name == key || name.hasPrefix(key + ".") { throw bad("\(key) escrito como tabela (\(h)); edite à mão") }
                    inTable = true; firstHeader = firstHeader ?? ls; t.keys.append("[" + h)
                }
                i = min(lineEnd(b, i) + 1, b.count)
                continue
            }
            var eq = i, q: UInt8 = 0
            while eq < b.count && b[eq] != nl && (q != 0 || b[eq] != UInt8(ascii: "=")) {
                if q == 0, b[eq] == UInt8(ascii: "\"") || b[eq] == UInt8(ascii: "'") { q = b[eq] } else if b[eq] == q { q = 0 }
                eq += 1
            }
            guard eq < b.count, b[eq] == UInt8(ascii: "=") else { throw bad("linha TOML que o app não entende") }
            var k = String(decoding: b[i..<eq], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            // chave com escape (`"disabled_skills"`) poderia ser a lista: o app nao desescapa, recusa
            if !inTable && k.contains("\\") { throw bad("chave TOML com escape (\(k))") }
            if k.count >= 2, k.first == k.last, k.first == "\"" || k.first == "'" { k = String(k.dropFirst().dropLast()) }
            var v = eq + 1
            while v < b.count && (b[v] == space || b[v] == tab) { v += 1 }
            // `key.sub = ...` (tambem `"key" . sub`) faz de `key` uma TABELA (nao a lista): ambiguo -> recusa
            let bare = k.filter { !"\"' \t".contains($0) }
            if bare.hasPrefix(key + ".") { throw bad("\(key) escrito como tabela (\(k)); edite à mão") }
            if bare == key && k != key { throw bad("\(key) escrita de outro jeito (\(k)); edite à mão") }
            guard k == key else {
                t.keys.append((inTable ? "." : "") + k)
                i = try skipValue(b, v)
                if !inTable { lastTop = i }
                continue
            }
            guard !inTable else { throw bad("\(key) dentro de uma tabela") }
            guard t.items == nil else { throw bad("\(key) repetida") }
            guard v < b.count, b[v] == UInt8(ascii: "[") else { throw bad("\(key) não é lista de strings") }
            let n = try flowList(b, at: v, limit: b.count, yaml: false)
            var e = n.end
            while e < b.count && (b[e] == space || b[e] == tab) { e += 1 }
            if e < b.count && b[e] == 0x23 { e = lineEnd(b, e) }
            guard e == b.count || b[e] == nl || b[e] == cr else { throw bad("\(key) seguida de outra coisa na linha") }
            t.flow = n; t.items = n.items.map { $0.value.scalar as? String ?? "" }
            i = min(lineEnd(b, e) + 1, b.count); lastTop = i
        }
        if t.items == nil { t.insertAt = lastTop ?? firstHeader ?? b.count; t.pre = Array("\(key) = [".utf8); t.post = Array("]\n".utf8) }
        return t
    }

    /// Indice da quebra de linha (ou do fim) a partir de `i`.
    static func lineEnd(_ b: [UInt8], _ i: Int) -> Int { var j = i; while j < b.count && b[j] != nl { j += 1 }; return j }

    /// Pula um valor TOML (strings de uma ou varias linhas, listas e tabelas em linha, comentario) e devolve o inicio da linha seguinte.
    static func skipValue(_ b: [UInt8], _ from: Int) throws -> Int {
        var j = from, depth = 0
        while j < b.count {
            let c = b[j]
            if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") {
                let triple = j + 2 < b.count && b[j + 1] == c && b[j + 2] == c
                j += triple ? 3 : 1
                while true {
                    guard j < b.count, triple || b[j] != nl else { throw bad("string sem fechar") }
                    if c == UInt8(ascii: "\"") && b[j] == 0x5C { j += 2; continue }
                    if b[j] == c && (!triple || (j + 2 < b.count && b[j + 1] == c && b[j + 2] == c)) { j += triple ? 3 : 1; break }
                    j += 1
                }
                continue
            }
            if c == 0x23 { j = lineEnd(b, j); continue }
            if c == UInt8(ascii: "[") || c == UInt8(ascii: "{") { depth += 1 }
            if c == UInt8(ascii: "]") || c == UInt8(ascii: "}") { depth -= 1 }
            if c == nl && depth <= 0 { return j + 1 }
            j += 1
        }
        guard depth <= 0 else { throw bad("lista sem fechar") }
        return b.count
    }
}
