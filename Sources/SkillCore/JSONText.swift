import Foundation

/// Leitor minimo de JSON/JSONC (comentarios `//` e `/* */`, virgula sobrando) que guarda onde (bytes UTF-8) fica cada valor, para
/// editar SO o trecho necessario: o resto do arquivo do usuario (ordem das chaves, recuo, comentarios) fica byte a byte igual.
/// Nao entendeu a estrutura = erro (quem chama recusa e nao grava nada).
struct JSONText {
    static let objectOpen = UInt8(ascii: "{"), arrayOpen = UInt8(ascii: "[")
    struct Node {
        var start = 0, end = 0           // faixa do valor no texto
        var open: UInt8 = 0              // "{", "[" ou 0 (escalar)
        var items: [Item] = []
        var scalar: Any = NSNull()
    }
    /// Membro de objeto (`key` + valor) ou elemento de lista. `start` = inicio da chave (ou do valor); `comma` = virgula logo depois.
    struct Item { var key: String?; var start: Int; var value: Node; var comma: Int? }
    struct Unreadable: Error {}

    let b: [UInt8]
    let root: Node
    /// Comentario de linha e `#` (TOML/YAML) em vez de `//`.
    var hash = false
    /// `json5`: aceita tambem chave sem aspas (identificador ASCII), string com aspas simples e numero JSON5 (hex, `+`, `.5`,
    /// Infinity/NaN). O resto do JSON5 (escape `\x`, string em varias linhas, identificador unicode) continua RECUSADO.
    init(_ b: [UInt8], json5: Bool = false) throws {
        self.b = b
        var p = Parser(b: b, json5: json5)
        root = try p.document()
    }
    /// Lista ja localizada por outro leitor (TOML/YAML): so para reaproveitar `inserting`/`removing`.
    init(raw b: [UInt8], list: Node) { self.b = b; root = list; hash = true }
    private func isComment(_ q: Int) -> Bool { hash ? q < b.count && b[q] == 0x23 : q + 1 < b.count && b[q] == 0x2F && b[q + 1] == 0x2F }

    /// Valor no formato do JSONSerialization (para comparar semanticamente). Chave repetida: vale a ultima.
    static func any(_ n: Node) -> Any {
        switch n.open {
        case objectOpen: var d: [String: Any] = [:]; for it in n.items { d[it.key ?? ""] = any(it.value) }; return d
        case arrayOpen: return n.items.map { any($0.value) }
        default: return n.scalar
        }
    }

    // MARK: Edicao (devolve o texto novo; o resto fica intacto)
    private static let blank: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
    private var nl: [UInt8] { b.contains(0x0D) ? [0x0D, 0x0A] : [0x0A] }
    private func lineStart(_ p: Int) -> Int { var s = p; while s > 0 && b[s - 1] != 0x0A { s -= 1 }; return s }
    private func atLineStart(_ p: Int) -> Bool { b[lineStart(p)..<p].allSatisfy { $0 == 0x20 || $0 == 0x09 } }
    private func indent(_ p: Int) -> [UInt8] { Array(b[lineStart(p)...].prefix { $0 == 0x20 || $0 == 0x09 }) }
    /// Recuo de um nivel: o das chaves da raiz, ou 2 espacos.
    private var unit: [UInt8] { root.items.first.flatMap { atLineStart($0.start) ? indent($0.start) : nil }.flatMap { $0.isEmpty ? nil : $0 } ?? [0x20, 0x20] }
    /// Itens um por linha? nil = vazio (quem chama decide pelo pai).
    func isMulti(_ c: Node) -> Bool? { c.items.last.map { atLineStart($0.start) } }

    private func applying(_ edits: [(Range<Int>, [UInt8])]) -> [UInt8] {
        var out = b
        for (r, s) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { out.replaceSubrange(r, with: s) }
        return out
    }
    func replacing(_ r: Range<Int>, _ s: [UInt8]) -> [UInt8] { applying([(r, s)]) }

    /// Acrescenta `t` (item ja pronto: `"k": v` ou valor) no fim de `c`, no estilo dos irmaos (uma linha ou um por linha, mesmo
    /// recuo). Comentario `//` no fim da linha do ultimo item continua com ele. `c` vazio: objeto abre em linhas se `multiIfEmpty`.
    func inserting(_ t: [UInt8], into c: Node, multiIfEmpty: Bool) -> [UInt8] {
        guard let last = c.items.last else {
            let inner = (c.start + 1)..<(c.end - 1)
            let body = c.open == Self.objectOpen && multiIfEmpty ? nl + indent(c.start) + unit + t + nl + indent(c.start) : t
            return applying([(b[inner].allSatisfy(Self.blank.contains) ? inner : inner.lowerBound..<inner.lowerBound, body)])
        }
        guard atLineStart(last.start) else {
            if let comma = last.comma { return replacing(comma + 1..<comma + 1, [0x20] + t) }
            return replacing(last.value.end..<last.value.end, Array(", ".utf8) + t)
        }
        var p = last.comma.map { $0 + 1 } ?? last.value.end, q = p
        while q < b.count && (b[q] == 0x20 || b[q] == 0x09) { q += 1 }
        if isComment(q) { while q < b.count && b[q] != 0x0A && b[q] != 0x0D { q += 1 }; p = q }
        let item = nl + indent(last.start) + t
        if last.comma != nil { return replacing(p..<p, item) }
        if p == last.value.end { return replacing(p..<p, [0x2C] + item) }
        return applying([(p..<p, item), (last.value.end..<last.value.end, [0x2C])])
    }

    /// Tira o item `k` de `c` com a virgula certa: um por linha = a linha inteira (com o comentario `//` dela); ultimo sem virgula
    /// tira a virgula do anterior (senao JSON estrito quebraria). Sobrou so espaco: `[]`/`{}`.
    func removing(_ k: Int, from c: Node) -> [UInt8] {
        let it = c.items[k], after = it.comma.map { $0 + 1 } ?? it.value.end
        if c.items.count == 1, (b[(c.start + 1)..<it.start] + b[after..<(c.end - 1)]).allSatisfy(Self.blank.contains) {
            return replacing((c.start + 1)..<(c.end - 1), [])
        }
        var edits: [(Range<Int>, [UInt8])] = []
        if atLineStart(it.start) {
            var q = after
            while q < b.count && (b[q] == 0x20 || b[q] == 0x09) { q += 1 }
            if isComment(q) { while q < b.count && b[q] != 0x0A && b[q] != 0x0D { q += 1 } }
            if q < b.count && b[q] == 0x0D { q += 1 }
            if q < b.count && b[q] == 0x0A { edits.append((lineStart(it.start)..<(q + 1), [])) } else { edits.append((it.start..<q, [])) }
            if it.comma == nil, k == c.items.count - 1, k > 0, let pc = c.items[k - 1].comma { edits.append((pc..<(pc + 1), [])) }
        } else if let comma = it.comma {
            var q = comma + 1
            while q < b.count && (b[q] == 0x20 || b[q] == 0x09) { q += 1 }
            edits.append((it.start..<q, []))
        } else if k > 0 {
            // a partir da VIRGULA do anterior: um comentario entre o valor anterior e a virgula (`"old" /* nota */, "pdf"`) fica
            edits.append(((c.items[k - 1].comma ?? c.items[k - 1].value.end)..<it.value.end, []))
        } else {
            edits.append((it.start..<it.value.end, []))
        }
        return applying(edits)
    }
}

private struct Parser {
    let b: [UInt8]
    var json5 = false
    var i = 0
    /// Aninhamento: `value()` e recursivo. Config de projeto e de terceiros; `[[[[...` aos milhares estourava a pilha e
    /// derrubava o app (revisao 11). Nenhuma config real chega perto de 128.
    var depth = 0
    static let maxDepth = 128
    typealias Node = JSONText.Node
    static let quote = UInt8(ascii: "'")
    static func isIdent(_ c: UInt8, first: Bool) -> Bool {
        (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || c == 0x5F || c == 0x24 || (!first && c >= 0x30 && c <= 0x39)
    }

    mutating func document() throws -> Node {
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { i = 3 }
        let v = try value()
        try trivia()
        guard i == b.count, v.open == JSONText.objectOpen else { throw JSONText.Unreadable() }
        return v
    }

    /// Espaco e comentarios.
    mutating func trivia() throws {
        while i < b.count {
            switch b[i] {
            case 0x20, 0x09, 0x0A, 0x0D: i += 1
            case 0x2F where i + 1 < b.count && b[i + 1] == 0x2F:
                while i < b.count && b[i] != 0x0A { i += 1 }
            case 0x2F where i + 1 < b.count && b[i + 1] == 0x2A:
                i += 2
                while i + 1 < b.count && !(b[i] == 0x2A && b[i + 1] == 0x2F) { i += 1 }
                guard i + 1 < b.count else { throw JSONText.Unreadable() }
                i += 2
            default: return
            }
        }
    }

    /// Pula uma string (com escapes; aspas duplas, ou simples no JSON5) e devolve o fim.
    mutating func string() throws -> Int {
        let q = b[i]
        i += 1
        while i < b.count {
            if b[i] == 0x5C { i += 2; continue }
            i += 1
            if b[i - 1] == q { return i }
        }
        throw JSONText.Unreadable()
    }

    /// Escalar decodificado pelo proprio JSONSerialization (numero, string com escapes, true/false/null).
    /// JSON5: string com aspas simples vira aspas duplas antes (`\'` -> `'`, `"` -> `\"`); numero que o JSON recusa vai por `Double`.
    func decode(_ s: Int, _ e: Int) throws -> Any {
        guard e > s, e <= b.count else { throw JSONText.Unreadable() }
        var t = Array(b[s..<e])
        if json5, t.first == Self.quote {
            var out: [UInt8] = [0x22], k = 1
            while k < t.count - 1 {
                if t[k] == 0x5C, t[k + 1] == Self.quote { out.append(Self.quote); k += 2; continue }
                if t[k] == 0x5C { out += t[k...(k + 1)]; k += 2; continue }
                if t[k] == 0x22 { out += [0x5C, 0x22] } else { out.append(t[k]) }
                k += 1
            }
            t = out + [0x22]
        }
        if let v = try? JSONSerialization.jsonObject(with: Data(t), options: .fragmentsAllowed) { return v }
        if json5, t.first != 0x22, let d = Double(String(decoding: t, as: UTF8.self)) { return d }
        throw JSONText.Unreadable()
    }

    mutating func value() throws -> Node {
        try trivia()
        guard i < b.count else { throw JSONText.Unreadable() }
        var n = Node()
        n.start = i
        let c = b[i]
        if c == JSONText.objectOpen || c == JSONText.arrayOpen {
            depth += 1; defer { depth -= 1 }
            guard depth <= Self.maxDepth else { throw JSONText.Unreadable() }   // fundo demais = formato nao entendido = recusa
            n.open = c
            i += 1
            let close = UInt8(ascii: c == JSONText.objectOpen ? "}" : "]")
            while true {
                try trivia()
                guard i < b.count else { throw JSONText.Unreadable() }
                if b[i] == close { break }
                let s = i
                var key: String?
                if c == JSONText.objectOpen {
                    if json5, Self.isIdent(b[i], first: true) {
                        while i < b.count, Self.isIdent(b[i], first: false) { i += 1 }
                        key = String(decoding: b[s..<i], as: UTF8.self)
                    } else {
                        guard b[i] == 0x22 || (json5 && b[i] == Self.quote) else { throw JSONText.Unreadable() }
                        let e = try string()
                        guard let k = try decode(s, e) as? String else { throw JSONText.Unreadable() }
                        key = k
                    }
                    try trivia()
                    guard i < b.count, b[i] == 0x3A else { throw JSONText.Unreadable() }
                    i += 1
                }
                let v = try value()
                try trivia()
                guard i < b.count else { throw JSONText.Unreadable() }
                var comma: Int?
                if b[i] == 0x2C { comma = i; i += 1 } else if b[i] != close { throw JSONText.Unreadable() }
                n.items.append(.init(key: key, start: s, value: v, comma: comma))
            }
            i += 1
        } else if c == 0x22 || (json5 && c == Self.quote) {
            let e = try string()
            n.scalar = try decode(n.start, e)
        } else {
            while i < b.count, !" \t\r\n,]}/:".utf8.contains(b[i]) { i += 1 }
            n.scalar = try decode(n.start, i)
        }
        n.end = i
        return n
    }
}
