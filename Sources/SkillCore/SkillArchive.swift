import Foundation

/// Arquivo da skill: antes de `skills update`/`remove`, um JSON pequeno por skill com os metadados do lock e o TEXTO do SKILL.md
/// (so ele, nunca outros arquivos). Nao e backup do conteudo (esse vive no upstream/deposito, invariante 3f): e o caminho de volta
/// quando o CLI troca ou apaga uma skill e o usuario quer ao menos o texto que tinha. Arquivos do proprio app, criados sem sobrescrever.
public enum SkillArchive {
    public static let maxText = 256 * 1024

    public struct Record: Codable, Sendable, Equatable {
        public var name: String, description: String, dir: String
        public var op: String                       // update | remove
        public var savedAt: String                  // ISO
        public var source: String?, sourceUrl: String?, skillPath: String?, skillFolderHash: String?   // entrada do lock
        public var contentHash: String?             // tree SHA da pasta (mesmo algoritmo do skillFolderHash)
        public var skillMDBytes: Int?               // tamanho do SKILL.md lido (nil = ilegivel)
        public var skillMD: String?                 // texto inteiro; nil se ilegivel ou acima de `maxText`
        public var note: String?
    }

    public struct Missing: Sendable, Equatable { public let name: String; public let reason: String }

    /// Depois do CLI: cada nome ainda esta no lock E na pasta global com SKILL.md legivel e cabecalho valido?
    public static func verify(_ names: [String], lock: LockFile) -> [Missing] {
        let entries: [String: [String: Any]]
        do { entries = try lock.entries() } catch { return names.map { Missing(name: $0, reason: "lock ilegível depois do comando") } }
        return names.compactMap { n in
            guard entries[n] != nil else { return Missing(name: n, reason: "saiu do lock") }
            let text: String
            do { text = try SkillDoc.read(dir: lock.skillsDir.appendingPathComponent(n).path) }
            catch { return Missing(name: n, reason: "sem SKILL.md legível na pasta global") }
            let p = Frontmatter.parse(text)
            if let bad = p.problems.first { return Missing(name: n, reason: "cabeçalho inválido (\(bad))") }
            if (p.fields["name"] ?? "").isEmpty { return Missing(name: n, reason: "cabeçalho sem name") }
            return nil
        }
    }

    /// Nome vira pasta: so nome simples (o lock ja recusa "/", "." e ".."; aqui vale tambem para nomes vindos do comando).
    static func folder(_ root: URL, _ name: String) throws -> URL {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != "..", !name.contains("\0") else { throw SkillsCommands.Invalid.argument(name) }
        return root.appendingPathComponent(name)
    }

    /// Grava um registro por nome. SKILL.md ilegivel ou ausente nao impede (fica so o metadado, com nota); falha de ESCRITA lanca:
    /// sem o arquivo o comando destrutivo nao roda.
    @discardableResult
    public static func save(_ names: [String], op: String, lock: LockFile, root: URL, now: Date = Date()) throws -> [URL] {
        // lock ilegivel ja foi barrado pelo GuardedRun; aqui so enriquece o registro (e a falha fica escrita nele, nunca vira "sem origem")
        var entries: [String: [String: Any]] = [:], lockNote: String?
        do { entries = try lock.entries() } catch { lockNote = "lock ilegível: \(error)" }
        let stamp = isoStamp(now)
        var out: [URL] = []
        for n in Array(Set(names)).sorted() {   // repetido abortava o comando com EEXIST (mesmo carimbo de segundo) -- caca de 15/10
            let dir = lock.skillsDir.appendingPathComponent(n)
            let e = entries[n] ?? [:]
            var r = Record(name: n, description: "", dir: dir.path, op: op, savedAt: stamp,
                           source: e["source"] as? String, sourceUrl: e["sourceUrl"] as? String, skillPath: e["skillPath"] as? String,
                           skillFolderHash: e["skillFolderHash"] as? String, note: lockNote)
            func add(_ s: String) { r.note = (r.note.map { $0 + "; " } ?? "") + s }
            do {
                let data = try Data(contentsOf: dir.appendingPathComponent("SKILL.md"))
                r.skillMDBytes = data.count
                if let s = String(data: data, encoding: .utf8) {
                    let f = Frontmatter.parse(s).fields
                    r.name = f["name"].flatMap { $0.isEmpty ? nil : $0 } ?? n
                    r.description = f["description"] ?? ""
                    if data.count <= maxText { r.skillMD = s } else { add("SKILL.md com \(data.count) bytes (acima de \(maxText)): só metadados") }
                } else { add("SKILL.md não é UTF-8: só metadados") }
            } catch { add("SKILL.md ilegível: \(error.localizedDescription)") }
            do { r.contentHash = try GitTree.sha(of: dir) } catch { add("hash da pasta indisponível") }
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let file = try folder(root, n).appendingPathComponent("\(stamp).json")
            try Backup.createNew(file, try enc.encode(r))
            out.append(file)
        }
        return out
    }

    /// Versoes guardadas de uma skill, mais nova primeiro. Arquivo que nao decodifica e pulado (o resto continua visivel).
    public static func list(_ name: String, root: URL) throws -> [(url: URL, record: Record)] {
        let d = try folder(root, name)
        guard FileManager.default.fileExists(atPath: d.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .compactMap { u in (try? JSONDecoder().decode(Record.self, from: Data(contentsOf: u))).map { (u, $0) } }
            .sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
    }
}
