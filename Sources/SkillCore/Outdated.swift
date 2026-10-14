import Foundation

/// Skills DESATUALIZADAS (decisao do usuario em 14/10, P-11 opcao b). O CLI `skills` 1.7.2 nao tem comando de checagem, entao o app
/// repete o que o proprio `skills update` faz para skills globais vindas do GitHub (upstream `src/update.ts` + `src/blob.ts`): UMA
/// chamada `GET /repos/<dono/repo>/git/trees/<ref>?recursive=1` por repositorio (sem ref: HEAD, main, master) e compara o SHA da pasta
/// `skillPath` com o `skillFolderHash` do lock.
/// SOMENTE LEITURA e SEM LOGIN: nunca le token nem credencial (limite do GitHub: 60 consultas/hora por IP). Nada e gravado; atualizar
/// continua sendo o `skills update` (delegar, nao possuir). Falha nunca vira "em dia": vira `.unknown` com o motivo.
public enum Outdated {
    public struct Entry: Sendable, Equatable {
        public let name: String       // chave do lock (pasta da skill)
        public let repo: String       // dono/repo
        public let ref: String?
        public let folder: String     // caminho da pasta dentro do repo ("" = raiz)
        public let lockHash: String
    }
    public enum Status: Sendable, Equatable {
        case current
        case outdated(remote: String)
        case unknown(String)
    }
    /// Uma consulta HTTP (injetavel nos testes).
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Entradas que da para checar (fonte GitHub `dono/repo` valida, `skillPath`, hash de 40 hex) e, das outras, o motivo.
    public static func entries(_ lock: [String: [String: Any]]) -> (check: [Entry], skipped: [String: String]) {
        var check: [Entry] = [], skipped: [String: String] = [:]
        for (name, e) in lock {
            let type = (e["sourceType"] as? String) ?? ""
            guard type == "github" else { skipped[name] = type.isEmpty ? "sem tipo de fonte" : "fonte \(type) (só GitHub é verificado)"; continue }
            guard let repo = e["source"] as? String, validRepo(repo) else { skipped[name] = "fonte GitHub inválida"; continue }
            guard let path = e["skillPath"] as? String, !path.isEmpty else { skipped[name] = "lock sem skillPath"; continue }
            // hash que nao e tree SHA (40 hex): o upstream clona o repo para comparar; o app nao baixa codigo
            guard let h = e["skillFolderHash"] as? String, h.range(of: #"^[0-9a-fA-F]{40}$"#, options: .regularExpression) != nil
            else { skipped[name] = "hash do lock não é um tree SHA do Git"; continue }
            let ref = (e["ref"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            check.append(Entry(name: name, repo: repo, ref: ref, folder: folder(fromSkillPath: path), lockHash: h.lowercased()))
        }
        return (check.sorted { $0.name < $1.name }, skipped)
    }

    /// `dono/repo` do GitHub: so os caracteres que o GitHub aceita (o valor vai para a URL; nada de `..`, `?`, `#` ou barra extra).
    static func validRepo(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { p in
            !p.isEmpty && p.count <= 100 && p != "." && p != ".." && p.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
        }
    }

    /// Mesmo mapeamento do upstream (`getSkillFolderHashFromTree`): `\` vira `/`, tira o `/SKILL.md` final (ou um `SKILL.md` solto)
    /// e a barra final.
    static func folder(fromSkillPath p: String) -> String {
        var f = p.replacingOccurrences(of: "\\", with: "/")
        if f.lowercased().hasSuffix("/skill.md") { f.removeLast(9) } else if f.lowercased() == "skill.md" { f = "" }
        while f.hasSuffix("/") { f.removeLast() }
        return f
    }

    /// SHA da pasta na resposta de `git/trees?recursive=1` (`nil` = a pasta nao esta la). Arvore truncada pelo GitHub: LANCA (a pasta
    /// pode so nao ter vindo; dizer "sumiu" seria mentir).
    static func hash(inTree data: Data, folder: String) throws -> String? {
        struct Tree: Decodable { let sha: String; let truncated: Bool?; let tree: [Node] }
        struct Node: Decodable { let path: String; let type: String; let sha: String }
        let t = try JSONDecoder().decode(Tree.self, from: data)
        if folder.isEmpty { return t.sha.lowercased() }
        if let n = t.tree.first(where: { $0.type == "tree" && $0.path == folder }) { return n.sha.lowercased() }
        if t.truncated == true { throw URLError(.cannotDecodeContentData) }
        return nil
    }

    static func request(repo: String, ref: String) -> URLRequest? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))   // como o encodeURIComponent do upstream
        guard validRepo(repo), let r = ref.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://api.github.com/repos/\(repo)/git/trees/\(r)?recursive=1") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        req.setValue("skillmanager", forHTTPHeaderField: "User-Agent")
        return req   // sem Authorization: nunca le nem envia token
    }

    /// Consulta o GitHub uma vez por (repo, ref) e devolve o estado de cada skill. Para ao bater no limite (o resto vira `.unknown`).
    /// `maxRequests` protege a cota de 60/h, que e do IP inteiro (outras ferramentas usam a mesma).
    public static func check(_ entries: [Entry], maxRequests: Int = 40, fetch: Fetch = Outdated.urlSession) async -> [String: Status] {
        var out: [String: Status] = [:]
        var used = 0, stop: String?
        let groups = Dictionary(grouping: entries) { "\($0.repo)#\($0.ref ?? "")" }
        for key in groups.keys.sorted() {
            let group = groups[key]!
            func all(_ s: Status) { for e in group { out[e.name] = s } }
            if let stop { all(.unknown(stop)); continue }
            var tree: Data?, last = "não encontrado no GitHub (repositório privado, renomeado ou apagado)"
            for ref in group[0].ref.map({ [$0] }) ?? ["HEAD", "main", "master"] {
                if used >= maxRequests { stop = "limite de \(maxRequests) consultas desta verificação"; break }
                guard let req = request(repo: group[0].repo, ref: ref) else { last = "endereço inválido"; break }
                used += 1
                do {
                    let (data, resp) = try await fetch(req)
                    if resp.statusCode == 200 { tree = data; break }
                    if resp.statusCode == 403 || resp.statusCode == 429 {
                        if resp.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" {
                            stop = "limite do GitHub sem login (60/h) atingido; tente mais tarde"
                        } else { last = "GitHub recusou (\(resp.statusCode))" }
                        break
                    }
                    if resp.statusCode != 404 && resp.statusCode != 422 { last = "GitHub respondeu \(resp.statusCode)"; break }
                } catch { last = "falha de rede: \(error.localizedDescription)"; break }
            }
            guard let tree else { all(.unknown(stop ?? last)); continue }
            for e in group {
                do {
                    if let remote = try hash(inTree: tree, folder: e.folder) {
                        out[e.name] = remote == e.lockHash ? .current : .outdated(remote: remote)
                    } else { out[e.name] = .unknown("pasta \(e.folder) não existe mais no repositório") }
                } catch { out[e.name] = .unknown("resposta do GitHub incompleta ou ilegível") }
            }
        }
        return out
    }

    /// Depois de um `skills update` (o lock mudou), recalcula SEM rede: hash novo do lock == o do GitHub -> em dia; hash mudou para
    /// outra coisa (ou sumiu do lock) -> desconhecida (so uma nova verificacao diz). Sem mudanca: fica como estava.
    public static func reconcile(_ result: [String: Status], before: [String: String], after: [String: String]) -> [String: Status] {
        result.reduce(into: [:]) { out, kv in
            let (name, s) = kv
            guard let old = before[name] else { out[name] = s; return }
            guard let new = after[name]?.lowercased() else { out[name] = .unknown("saiu do lock depois da verificação"); return }
            if new == old.lowercased() { out[name] = s; return }
            if case .outdated(let remote) = s, remote == new { out[name] = .current; return }
            out[name] = .unknown("o lock mudou depois da verificação: verifique de novo")
        }
    }

    public static let urlSession: Fetch = { req in
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
