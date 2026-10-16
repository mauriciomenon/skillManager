import Foundation

/// Editar o cabecalho do SKILL.md (description, name) no lugar, sem tocar no corpo.
/// O valor novo e sempre gravado entre aspas duplas numa linha: assim nunca cai nos casos que o parser estrito do `skills` rejeita
/// (": " sem aspas, indicador reservado no inicio etc.). Toda escrita passa por `Backup.safeEdit` (invariante 1).
public enum SkillDoc {
    public enum EditError: Error, CustomStringConvertible {
        case noHeaderEnd, verifyFailed(String), partial(done: Int, total: Int, path: String, error: String)
        public var description: String {
            switch self {
            case .noHeaderEnd: "O cabeçalho do SKILL.md abre com --- mas não fecha: corrija à mão antes."
            case .verifyFailed(let k): "Depois de editar, o campo \(k) não foi lido de volta igual: nada foi gravado."
            case .partial(let d, let t, let p, let e): "Gravado em \(d) de \(t) cópias. Falhou em \(p): \(e)"
            }
        }
    }

    /// Escalar YAML entre aspas duplas. Quebras de linha viram espaco (a descricao e lida como uma frase).
    static func quoted(_ v: String) -> String {
        let flat = v.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return "\"" + flat.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Valor como o parser vai le-lo depois de gravado (para conferir).
    public static func normalized(_ v: String) -> String {
        v.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Troca (ou acrescenta) `key:` no cabecalho. Remove as linhas de continuacao do valor antigo (`>`/`|` multilinha).
    /// Mantem BOM, CRLF, as demais chaves e o corpo intactos. Sem cabecalho, cria um.
    public static func setField(_ text: String, key: String, value: String) throws -> String {
        let bom = text.hasPrefix("\u{FEFF}")
        let body = bom ? String(text.dropFirst()) : text
        let eol = body.contains("\r\n") ? "\r\n" : "\n"
        var lines = body.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        let newLine = "\(key): \(quoted(value))"

        if lines.first?.trimmingCharacters(in: .whitespaces) != "---" {
            lines = ["---", newLine, "---"] + lines
        } else {
            guard let end = lines.dropFirst().firstIndex(where: { $0.hasPrefix("---") && $0.trimmingCharacters(in: .whitespaces) == "---" }) else { throw EditError.noHeaderEnd }
            if let start = (1..<end).first(where: { lines[$0].hasPrefix(key + ":") }) {
                // continuacao = linhas indentadas (ou vazias seguidas de indentadas) ate a proxima chave
                var stop = start + 1
                while stop < end {
                    let l = lines[stop]
                    if l.hasPrefix(" ") || l.hasPrefix("\t") { stop += 1; continue }
                    if l.trimmingCharacters(in: .whitespaces).isEmpty,
                       let next = (stop + 1..<end).first(where: { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }),
                       lines[next].hasPrefix(" ") || lines[next].hasPrefix("\t") { stop += 1; continue }
                    break
                }
                lines.replaceSubrange(start..<stop, with: [newLine])
            } else {
                // depois de `name:` se houver (ordem habitual), senao logo no inicio
                let at = (1..<end).first(where: { lines[$0].hasPrefix("name:") }).map { $0 + 1 } ?? 1
                lines.insert(newLine, at: at)
            }
        }
        let out = (bom ? "\u{FEFF}" : "") + lines.joined(separator: eol)
        guard Frontmatter.parse(out).fields[key] == normalized(value) else { throw EditError.verifyFailed(key) }
        return out
    }

    /// Grava o campo em TODAS as copias (identicas) da skill. Cada arquivo: backup antes, escrita atomica, recusa se mudou no meio.
    /// Para no primeiro erro; devolve quantas foram gravadas para a tela dizer a verdade.
    @discardableResult
    public static func save(dirs: [String], key: String, value: String, backup: Backup) throws -> Int {
        try requireAllWritable(dirs)
        var done = 0
        for d in dirs {
            do {
                let md = try checkedURL(dir: d)
                try backup.safeEdit(md, reason: "skill-md-\(key)") { old in
                    return Data(try setField(try text(old), key: key, value: value).utf8)
                }
            } catch {
                throw EditError.partial(done: done, total: dirs.count, path: d + "/SKILL.md", error: "\(error)")
            }
            done += 1
        }
        return done
    }

    /// Busca no CONTEUDO do SKILL.md (cabecalho + corpo) de cada alvo `(id, pasta)`. Arquivo ilegivel nao vira "sem resultado"
    /// em silencio: e contado em `unreadable` para a tela dizer. Para cedo se a tarefa for cancelada (o usuario continuou digitando).
    public static func bodyMatches(_ targets: [(id: String, dir: String)], query: String, regex: Bool = false) -> (hits: Set<String>, unreadable: Int) {
        var hits = Set<String>(), bad = 0
        let re = regex ? try? NSRegularExpression(pattern: query, options: [.caseInsensitive]) : nil
        if regex && re == nil { return ([], 0) }     // regex invalida: a tela ja mostra o erro
        for t in targets {
            if Task.isCancelled { break }
            do {
                let text = try read(dir: t.dir)
                let hit = re.map { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
                    ?? (text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
                if hit { hits.insert(t.id) }
            } catch { bad += 1 }
        }
        return (hits, bad)
    }

    /// Texto do SKILL.md para leitura na tela. Erro propaga (ilegivel != vazio).
    /// Grava o SKILL.md INTEIRO (editado pelo usuario) em todas as copias identicas, backup antes de cada uma. Recusa ANTES de gravar
    /// se o cabecalho ficaria invalido para o leitor estrito do `skills` (a skill sumiria dele) ou sem name/description.
    /// `original` = o texto que o editor abriu: se algum arquivo mudou desde entao (outra interface, outro editor), RECUSA em vez de
    /// sobrescrever. nil = sem essa checagem (uso interno).
    @discardableResult
    public static func saveWhole(dirs: [String], text: String, original: String? = nil, backup: Backup) throws -> Int {
        let p = Frontmatter.parse(text)
        if let bad = p.problems.first { throw EditError.verifyFailed("cabeçalho YAML (\(bad))") }
        if let bad = strictHeaderProblem(text) { throw EditError.verifyFailed("cabeçalho YAML (\(bad))") }
        guard !(p.fields["name"] ?? "").isEmpty else { throw EditError.verifyFailed("name") }
        guard !(p.fields["description"] ?? "").isEmpty else { throw EditError.verifyFailed("description") }
        try requireAllWritable(dirs)
        var done = 0
        for d in dirs {
            do {
                let md = try checkedURL(dir: d)
                try backup.safeEdit(md, reason: "skill-md-whole") { old in
                    if let original, old != Data(original.utf8) { throw EditError.verifyFailed("o arquivo mudou desde que foi aberto (recarregue antes de salvar)") }
                    return Data(text.utf8)
                }
            }
            catch { throw EditError.partial(done: done, total: dirs.count, path: d + "/SKILL.md", error: "\(error)") }
            done += 1
        }
        return done
    }

    /// Todas as copias tem de poder ser gravadas ANTES da primeira escrita: senao uma pasta somente leitura no meio deixava copias
    /// "identicas" divergentes (umas novas, outras velhas).
    static func requireAllWritable(_ dirs: [String]) throws {
        for d in dirs {
            let md = try checkedURL(dir: d)
            guard FileManager.default.isWritableFile(atPath: md.path),
                  FileManager.default.isWritableFile(atPath: md.deletingLastPathComponent().path) else {   // escrita atomica recria o arquivo na pasta
                throw EditError.verifyFailed("sem permissão de escrita em \(md.path): nenhuma cópia foi alterada")
            }
        }
    }

    /// O parser leniente junta uma linha solta ao valor anterior; o leitor estrito do `skills` rejeita. No cabecalho, toda linha
    /// nao vazia sem recuo tem de ser `chave:` (ou comentario).
    static func strictHeaderProblem(_ text: String) -> String? {
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text   // BOM nao pode esconder o "---" (o teste pularia)
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        var inlineValue = false   // a ultima chave ja tem valor na mesma linha (texto simples, nao bloco | ou >)
        for l in lines.dropFirst() {
            if l.hasPrefix("---"), l.trimmingCharacters(in: .whitespaces) == "---" { return nil }   // fim so na coluna 0 (recuado = texto de bloco)
            guard let c = l.first else { continue }
            if c == " " || c == "\t" {
                // recuo depois de `chave: texto` com `outra: valor` = mapa aninhado dentro de texto: o leitor estrito recusa
                if inlineValue, l.range(of: #"^\s+[A-Za-z0-9_-]+:(\s|$)"#, options: .regularExpression) != nil { return "chave recuada dentro de um texto: \(l.prefix(40))" }
                continue
            }
            if c == "#" { continue }
            guard let r = l.range(of: #"^[A-Za-z0-9_-]+:"#, options: .regularExpression), l[r.upperBound...].first.map({ $0 == " " || $0 == "\t" }) ?? true else {
                return "linha sem “chave:”: \(l.prefix(40))"
            }
            let v = l[r.upperBound...].trimmingCharacters(in: .whitespaces)
            inlineValue = !v.isEmpty && !v.hasPrefix("|") && !v.hasPrefix(">") && !v.hasPrefix("#")
        }
        return "cabeçalho sem o “---” de fechamento"
    }

    public static func read(dir: String) throws -> String { try text(try readData(dir: dir)) }

    /// Teto de leitura do SKILL.md: um arquivo maior que isso nao e instrucao de skill, e ler tudo esgotaria a memoria.
    public static let maxBytes = 4 * 1024 * 1024

    public enum Refused: Error, CustomStringConvertible {
        case escapes(String), notRegular(String), tooLarge(String, Int)
        public var description: String {
            switch self {
            case .escapes(let p): return "SKILL.md é um atalho para fora da pasta da skill (\(p)): não foi lido nem gravado"
            case .notRegular(let p): return "SKILL.md não é um arquivo comum (\(p))"
            case .tooLarge(let p, let n): return "SKILL.md com \(n) bytes, acima do limite de \(maxBytes) (\(p))"
            }
        }
    }

    /// O SKILL.md da pasta, ja resolvido, SO se ficar dentro da pasta real da skill. Um repo de projeto ou de plugin pode trazer
    /// `SKILL.md -> ~/.aws/credentials`: ler levaria o segredo ao prompt de IA, gravar corromperia o arquivo de fora.
    public static func checkedURL(dir: String) throws -> URL {
        let root = URL(fileURLWithPath: dir).resolvingSymlinksInPath()
        let md = root.appendingPathComponent("SKILL.md").resolvingSymlinksInPath()
        guard md.deletingLastPathComponent().path == root.path || md.path.hasPrefix(root.path + "/") else { throw Refused.escapes(md.path) }
        return md
    }

    /// Bytes do SKILL.md: arquivo regular (nunca FIFO, que travaria o scan, nem dispositivo como /dev/zero) e ate `maxBytes`.
    public static func readData(dir: String) throws -> Data {
        let md = try checkedURL(dir: dir)
        let fd = open(md.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard (st.st_mode & S_IFMT) == S_IFREG else { throw Refused.notRegular(md.path) }
        guard st.st_size <= maxBytes else { throw Refused.tooLarge(md.path, Int(st.st_size)) }
        let data = try h.read(upToCount: maxBytes + 1) ?? Data()
        guard data.count <= maxBytes else { throw Refused.tooLarge(md.path, data.count) }   // cresceu entre o fstat e a leitura
        return data
    }
    /// UTF-8 COM o BOM: String(data:encoding:) o tira, e sem devolve-lo salvar comparava texto sem BOM com o disco com BOM
    /// ("o arquivo mudou desde que foi aberto") e setField nao tinha BOM para manter (caca de 15/10).
    static func text(_ data: Data) throws -> String {
        guard let s = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return data.starts(with: [0xEF, 0xBB, 0xBF]) && !s.hasPrefix("\u{FEFF}") ? "\u{FEFF}" + s : s
    }
}
