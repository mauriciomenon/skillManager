import Foundation

/// O que o `skills update` (e `add -g -y`) vai APAGAR fora da pasta global. Fonte do `skills` 1.7.2: o update reinstala cada skill
/// com `add <fonte> --skill <nome> -g -y`, sem `-a`, ou seja, em TODA ferramenta detectada. Nas ferramentas com pasta propria (nao
/// "universais": o `skills` so trata como universal quem le `.agents/skills`), `createSymlink` faz `rm -r` na pasta real que estiver
/// em `<pasta da ferramenta>/<nome>` e poe um atalho no lugar, sem backup. Copia identica a da pasta global nao perde nada; versao
/// DIFERENTE some. Esta lista e o aviso; o usuario decide se guarda antes no lixo do app (`keep`) ou segue assim mesmo.
public enum CLIOverwrite {
    public struct AtRisk: Sendable, Hashable, Identifiable {
        public var id: String { path }
        public let name: String, tools: [String], path: String
        public let hash: String?        // nil = pasta ilegivel (conta como diferente: ilegivel nunca vira "igual")
    }

    /// Versoes DIFERENTES da pasta global que o CLI apagaria ao reinstalar `names`. Le o disco (fora da main thread).
    public static func atRisk(names: [String], depot: URL, harnesses: [HarnessSpec] = Harnesses.all,
                              home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              env: [String: String] = ProcessInfo.processInfo.environment) throws -> [AtRisk] {
        let depotReal = depot.resolvingSymlinksInPath().path
        var dirs: [String: (url: URL, tools: [String])] = [:]          // pastas compartilhadas por varias ferramentas: uma entrada so
        for s in harnesses where s.projectDir != ".agents/skills" {
            guard let d = Harnesses.globalDir(s, home: home, env: env) else { continue }
            let real = d.resolvingSymlinksInPath().path
            guard real != depotReal else { continue }
            dirs[real, default: (d, [])].tools.append(s.id)
        }
        var out: [AtRisk] = []
        for name in Set(names).sorted() {
            let want = try depotHash(depot.appendingPathComponent(name))
            for (_, d) in dirs.sorted(by: { $0.key < $1.key }) {
                let p = d.url.appendingPathComponent(name)
                guard try isRealDir(p) else { continue }
                let have: String? = (try? GitTree.sha(of: p)) ?? nil
                if have != nil, have == want { continue }
                out.append(AtRisk(name: name, tools: d.tools.sorted(), path: p.path, hash: have))
            }
        }
        return out
    }

    /// Guarda as versoes no lixo do app ANTES do comando, revalidando no disco: se a pasta mudou desde o aviso, recusa tudo o que
    /// falta (o usuario aprovou o que viu). O que ja foi movido fica no lixo, com Devolver; o erro impede o comando de rodar.
    public static func keep(_ items: [AtRisk], trash: URL = AppTrash.root) throws -> [URL] {
        var moved: [URL] = []
        for i in items {
            let u = URL(fileURLWithPath: i.path)
            guard try isRealDir(u) else { continue }                    // ja saiu: nada a guardar
            let now: String? = (try? GitTree.sha(of: u)) ?? nil
            guard now == i.hash else { throw Changed(path: i.path) }
            moved.append(try AppTrash.move(u, reason: "versão diferente de \(i.name) em \(i.tools.joined(separator: ", ")), guardada antes do skills", root: trash))
        }
        return moved
    }

    public struct Changed: Error, LocalizedError {
        public let path: String
        public var errorDescription: String? { "a pasta mudou depois do aviso: \(path). Nada foi executado; abra o plano de novo." }
    }

    /// lstat: so pasta REAL conta (atalho o CLI troca sem perder conteudo). "Nao existe" = false; outro erro propaga.
    static func isRealDir(_ u: URL) throws -> Bool {
        var st = stat()
        guard lstat(u.path, &st) == 0 else {
            if errno == ENOENT || errno == ENOTDIR { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    private static func depotHash(_ u: URL) throws -> String? {
        guard try isRealDir(u) || FileManager.default.fileExists(atPath: u.path) else { return nil }
        return try GitTree.sha(of: u)
    }
}
