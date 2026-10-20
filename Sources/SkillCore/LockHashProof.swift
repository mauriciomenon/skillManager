import Foundation

/// Prova de conteudo para o hash do lock quando o `GitTree` local nao o reproduz sozinho (achado de 17/10: Linux real + fonte do
/// CLI `skills` 1.7.2). O hash do lock so e a arvore da pasta no caso comum; ha dois outros:
/// - skill na RAIZ do repo: o lock guarda o SHA do COMMIT (`getSkillFolderHashFromTree` devolve o `sha` da resposta), nao da arvore;
/// - o CLI nao copia `metadata.json`, `.git`, `__pycache__`, `__pypackages__` (`copyDirectory`), mas o hash e a arvore COM eles.
/// UMA chamada `git/trees/<hash>?recursive=1` (o GitHub aceita commit ou arvore) da a lista completa; dela se recalcula, sem rede,
/// a arvore que a copia local deve ter. Enderecamento por conteudo: o resultado vale para sempre (`lock_hash_proof`).
/// Sem login e somente leitura, como `Outdated`.
public enum LockHashProof {
    static let excludedFiles: Set<String> = ["metadata.json"]
    static let excludedDirs: Set<String> = [".git", "__pycache__", "__pypackages__"]

    public enum Outcome: Equatable, Sendable {
        case localTree(String)      // arvore que a copia local deve ter
        case unprovable(String)     // definitivo (nao se consulta de novo): motivo
    }
    public enum Result: Equatable, Sendable {
        case done(Outcome)          // guardar no cache
        case retry(String)          // falha passageira (rede, limite, repo sumido): nao guardar
    }

    /// Arvore local esperada a partir da resposta de `git/trees/<sha>?recursive=1`.
    static func expectedLocalTree(fromRecursiveTree data: Data) throws -> Outcome {
        struct Tree: Decodable { let truncated: Bool?; let tree: [Node] }
        struct Node: Decodable { let path: String; let mode: String; let type: String; let sha: String }
        let t = try JSONDecoder().decode(Tree.self, from: data)
        if t.truncated == true { return .unprovable("repositório grande demais para o GitHub listar inteiro") }
        final class Dir { var files: [GitTree.Entry] = []; var dirs: [String: Dir] = [:] }
        let root = Dir()
        for n in t.tree where n.type == "blob" {        // pastas saem dos caminhos; submodulo (commit) chega vazio e o Git ignora
            let parts = n.path.split(separator: "/").map(String.init)
            guard let name = parts.last, !parts.dropLast().contains(where: excludedDirs.contains), !excludedFiles.contains(name) else { continue }
            // o CLI desreferencia links ao copiar: o arquivo local tem o CONTEUDO do destino, que esta resposta nao traz
            if n.mode == "120000" { return .unprovable("o repositório tem link simbólico (\(n.path)); a cópia local tem o conteúdo do destino") }
            guard let sha = rawSHA(n.sha) else { throw URLError(.cannotDecodeContentData) }
            var d = root
            for p in parts.dropLast() { if let s = d.dirs[p] { d = s } else { let s = Dir(); d.dirs[p] = s; d = s } }
            d.files.append(GitTree.Entry(name: name, isDir: false, mode: n.mode, sha: sha))
        }
        func hash(_ d: Dir) -> Data? {
            GitTree.treeObject(d.files + d.dirs.compactMap { name, sub in hash(sub).map { GitTree.Entry(name: name, isDir: true, mode: "40000", sha: $0) } })
        }
        guard let h = hash(root) else { return .unprovable("nada que o skills copie") }
        return .localTree(GitTree.hex(h))
    }

    static func rawSHA(_ hex: String) -> Data? {
        guard hex.count == 40 else { return nil }
        var out = Data(capacity: 20), i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            out.append(b); i = j
        }
        return out
    }

    /// Uma consulta. 404/422 = repo privado, renomeado ou apagado: pode voltar, entao e `retry`, nunca cache.
    public static func resolve(repo: String, lockHash: String, fetch: Outdated.Fetch = Outdated.urlSession) async -> Result {
        guard lockHash.range(of: #"^[0-9a-fA-F]{40}$"#, options: .regularExpression) != nil else {
            return .done(.unprovable("hash do lock não é SHA do Git (o skills calcula outro hash para fontes que não são do GitHub)"))
        }
        guard let req = Outdated.request(repo: repo, ref: lockHash.lowercased()) else { return .retry("endereço inválido") }
        do {
            let (data, resp) = try await fetch(req)
            switch resp.statusCode {
            case 200:
                do { return .done(try expectedLocalTree(fromRecursiveTree: data)) } catch { return .retry("resposta do GitHub ilegível") }
            case 403, 429: return .retry(resp.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" ? "limite do GitHub sem login (60/h)" : "GitHub recusou (\(resp.statusCode))")
            default: return .retry("GitHub respondeu \(resp.statusCode) (repositório privado, renomeado ou apagado?)")
            }
        } catch { return .retry("falha de rede: \(error.localizedDescription)") }
    }
}

public extension Database {
    /// hash do lock -> arvore local equivalente (so os provados).
    func lockHashEquivalents() throws -> [String: String] {
        try query("SELECT lock_hash, local_tree FROM lock_hash_proof WHERE local_tree IS NOT NULL").reduce(into: [:]) { m, r in
            if let k = r["lock_hash"]?.string, let v = r["local_tree"]?.string { m[k] = v }
        }
    }

    /// Cache por hash do lock. Recalculavel: nunca entra no backup do estado.
    func saveLockHashProof(_ lockHash: String, _ o: LockHashProof.Outcome) throws {
        let (tree, note): (String?, String?) = switch o { case .localTree(let t): (t, nil); case .unprovable(let w): (nil, w) }
        try exec("INSERT OR REPLACE INTO lock_hash_proof(lock_hash, local_tree, note, checked_at) VALUES(?,?,?,?)",
                 [.text(lockHash.lowercased()), tree.map { .text($0) } ?? .null, note.map { .text($0) } ?? .null, .text(isoStamp())])
    }

    /// Skills do GitHub cujo conteudo local ainda nao confere com o lock e cujo hash nunca foi consultado: (repo, hash), sem repetir hash.
    func pendingLockHashProofs() throws -> [(repo: String, lockHash: String)] {
        let done = Set(try query("SELECT lock_hash FROM lock_hash_proof").compactMap { $0["lock_hash"]?.string })
        // Qualquer copia pura nao verificada, nao so a do deposito: skill que SAIU do deposito deixa so copias em ferramentas, e e
        // justamente a que o Restaurar precisa provar (Codex, 19/10).
        let unverified = Set(try query("SELECT path FROM skill WHERE kind='pure' AND verified=0 AND local_hash IS NOT NULL").compactMap {
            $0["path"]?.string.map { URL(fileURLWithPath: $0).lastPathComponent } })
        var seen = Set<String>(), out: [(String, String)] = []
        for r in try query("SELECT name, entry_json FROM lock_evidence WHERE in_lock=1 ORDER BY name") {
            guard let n = r["name"]?.string, unverified.contains(n), let j = r["entry_json"]?.string,
                  let d = try? JSONSerialization.jsonObject(with: Data(j.utf8)) as? [String: Any],
                  (d["sourceType"] as? String) == "github", let repo = d["source"] as? String, Outdated.validRepo(repo),
                  let h = (d["skillFolderHash"] as? String)?.lowercased(), !done.contains(h), seen.insert(h).inserted else { continue }
            out.append((repo, h))
        }
        return out
    }
}

public extension Database {
    /// Consulta o GitHub para os hashes pendentes (no maximo `maxRequests`: a cota sem login e 60/h por IP) e guarda o que for
    /// definitivo. So roda quando o usuario pede (rede). Depois, um rescan atualiza "Verificada".
    func resolvePendingLockHashProofs(maxRequests: Int = 20, fetch: Outdated.Fetch = Outdated.urlSession) async throws
        -> (proved: Int, unprovable: Int, failed: [String]) {
        var proved = 0, unprovable = 0, failed: [String] = []
        for p in try pendingLockHashProofs().prefix(maxRequests) {
            switch await LockHashProof.resolve(repo: p.repo, lockHash: p.lockHash, fetch: fetch) {
            case .done(let o):
                try saveLockHashProof(p.lockHash, o)
                if case .localTree = o { proved += 1 } else { unprovable += 1 }
            case .retry(let why): failed.append("\(p.repo): \(why)")
            }
        }
        return (proved, unprovable, failed)
    }
}

/// Conteudo local confere com o hash do lock: direto, ou pela arvore equivalente provada (`LockHashProof`).
func contentMatches(local: String?, lock: String?, equivalents: [String: String]) -> Bool {
    guard let local, let lock else { return false }
    return local == lock || equivalents[lock.lowercased()] == local
}
