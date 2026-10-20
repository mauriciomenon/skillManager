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
            guard real != depotReal, !real.hasPrefix(depotReal + "/") else { continue }
            dirs[real, default: (d, [])].tools.append(s.id)
        }
        var out: [AtRisk] = []
        for name in Set(names).sorted() {
            // Falha FECHADA por skill: copia da pasta global ilegivel = nada "bate", toda pasta real dessa skill entra no aviso
            // (antes, um erro aqui derrubava a lista inteira e o usuario podia executar sem protecao nenhuma).
            let want: String?
            do { want = try depotHash(depot.appendingPathComponent(name)) } catch { want = nil }
            for (_, d) in dirs.sorted(by: { $0.key < $1.key }) {
                let p = d.url.appendingPathComponent(name)
                let real: Bool
                do { real = try isRealDir(p) } catch { out.append(AtRisk(name: name, tools: d.tools.sorted(), path: p.path, hash: nil)); continue }
                guard real else { continue }
                let have: String? = (try? GitTree.sha(of: p)) ?? nil
                // o hash ignora `.git`: clone com historico local e arvore igual perderia os commits; conta como risco
                let isClone = FileManager.default.fileExists(atPath: p.appendingPathComponent(".git").path)
                if !isClone, have != nil, have == want { continue }
                out.append(AtRisk(name: name, tools: d.tools.sorted(), path: p.path, hash: have))
            }
        }
        return out
    }

    /// Pastas em risco AGORA que nao estavam no aviso mostrado: o usuario nao as viu, entao o comando nao pode seguir.
    public static func appearedSince(_ shown: [AtRisk], names: [String], depot: URL, harnesses: [HarnessSpec] = Harnesses.all,
                                     home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                     env: [String: String] = ProcessInfo.processInfo.environment) throws -> [AtRisk] {
        let seen = Set(shown.map(\.path))
        return try atRisk(names: names, depot: depot, harnesses: harnesses, home: home, env: env).filter { !seen.contains($0.path) }
    }

    /// Guarda as versoes no lixo do app ANTES do comando, revalidando no disco: se a pasta mudou desde o aviso, recusa tudo o que
    /// falta (o usuario aprovou o que viu). O que ja foi movido fica no lixo, com Devolver; o erro impede o comando de rodar.
    public struct Moved: Sendable { public let from: String; public let dest: URL }

    public static func keep(_ items: [AtRisk], trash: URL = AppTrash.root, depot: URL = LockFile.standard().skillsDir) throws -> [Moved] {
        // 1) valida TUDO antes de mover qualquer coisa; 2) move; se um movimento falhar, devolve os ja movidos
        var todo: [(URL, AtRisk)] = []
        for i in items {
            let u = URL(fileURLWithPath: i.path)
            guard try isRealDir(u) else { continue }                    // ja saiu: nada a guardar
            let now: String? = (try? GitTree.sha(of: u)) ?? nil
            guard now == i.hash else { throw Changed(path: i.path) }
            // nunca algo que, resolvido, mora dentro da pasta global (uma ferramenta cuja pasta e atalho para uma subpasta dela)
            let real = u.deletingLastPathComponent().resolvingSymlinksInPath().path, d = depot.resolvingSymlinksInPath().path
            guard real != d, !real.hasPrefix(d + "/") else { throw Changed(path: i.path) }
            todo.append((u, i))
        }
        var moved: [Moved] = []
        do {
            for (u, i) in todo {
                let dest = try AppTrash.move(u, reason: "versão diferente de \(i.name) em \(i.tools.joined(separator: ", ")), guardada antes do skills", root: trash)
                moved.append(Moved(from: u.path, dest: dest))
            }
        } catch { _ = giveBack(moved, trash: trash, depot: depot); throw error }
        return moved
    }

    /// Depois do comando (ou se ele nao rodou): o `skills update` so reinstala quem TEM atualizacao. Pasta guardada cujo lugar continua
    /// livre voltou a ser a unica copia da ferramenta: devolve. Onde o CLI ja pos o atalho, a versao antiga fica no lixo (Recuperacao).
    public static func giveBack(_ moved: [Moved], trash: URL = AppTrash.root, depot: URL = LockFile.standard().skillsDir)
        -> (back: [String], stayed: [String], failed: [String]) {
        var back: [String] = [], stayed: [String] = [], failed: [String] = []
        for m in moved {
            var st = stat()
            if lstat(m.from, &st) == 0 { stayed.append(m.from); continue }          // o CLI pos algo no lugar
            guard errno == ENOENT else { failed.append(m.from); continue }
            do { try AppTrash.restore(from: m.from, dest: m.dest.path, root: trash, depot: depot); back.append(m.from) }
            catch { failed.append(m.from) }                                         // fica no lixo, com Devolver
        }
        return (back, stayed, failed)
    }

    public struct Changed: Error, LocalizedError {
        public let path: String
        public init(path: String) { self.path = path }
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
