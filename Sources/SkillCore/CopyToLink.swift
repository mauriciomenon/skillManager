import Foundation

/// STATUS 9: trocar uma COPIA identica (pasta real numa ferramenta, conteudo igual ao da pasta global) por um ATALHO para a pasta global,
/// o modelo padrao do usuario (global + symlink: conteudo unico em `~/.agents/skills`). A ferramenta continua vendo a mesma skill; o que
/// muda e que a proxima atualizacao vale para ela tambem.
/// Seguro por construcao: a copia vai para a LIXEIRA (nunca apagada), so se ainda for identica (hash Git da pasta) a da pasta global, e o
/// atalho e criado pelo `LinkOps` (revalidado). Lixeira + atalho entram no MESMO lote: "Desfazer ultimo" tira o atalho e devolve a pasta.
/// Escopo GLOBAL: copia de projeto e escolha do usuario (CLAUDE.md 3c) e fica como esta. Plugin: a pasta e do plugin, fica de fora.
public struct CopyToLinkPlan: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public var id: String { path }
        public let dir: String       // nome da skill (pasta)
        public let path: String      // a copia
        public let tools: [String]   // ferramentas que leem este caminho
    }
    public var entries: [Entry]
}

public extension Database {
    /// Somente leitura. `dirs` limita as skills (nil = todas).
    func copyToLinkPlan(dirs: Set<String>? = nil) throws -> CopyToLinkPlan {
        var byPath: [String: (dir: String, tools: Set<String>)] = [:]
        for e in try query("SELECT * FROM exposure WHERE mode = 'copy' AND scope = 'global' ORDER BY path").compactMap(Self.exposure) {
            guard e.kind == .pure, dirs?.contains(e.skillDir) ?? true else { continue }
            byPath[e.path, default: (e.skillDir, [])].tools.insert(e.tool)
        }
        return CopyToLinkPlan(entries: byPath.map { .init(dir: $0.value.dir, path: $0.key, tools: $0.value.tools.sorted()) }.sorted { ($0.dir, $0.path) < ($1.dir, $1.path) })
    }

    struct CopyToLinkResult: Sendable, Equatable { public var converted = 0, refused: [String] = [] }

    /// Aplica revalidando CADA copia no disco. Recusa (e nao toca) o que nao for mais pasta real identica dentro de uma raiz permitida.
    @discardableResult
    func applyCopyToLink(_ plan: CopyToLinkPlan, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser,
                         batch: String = UUID().uuidString, trash: URL = AppTrash.root) throws -> CopyToLinkResult {
        let allowed = try allowedRoots(lock: lock, home: home)
        let fm = FileManager.default
        let depot = lock.skillsDir
        let depotReal = depot.resolvingSymlinksInPath().path
        var res = CopyToLinkResult()
        for e in plan.entries {
            func refuse(_ why: String) { res.refused.append("\(e.path): \(why)") }
            let u = URL(fileURLWithPath: e.path), global = depot.appendingPathComponent(e.dir)
            guard Restore.safeName(e.dir), u.lastPathComponent == e.dir else { refuse("nome inesperado"); continue }
            guard LinkOps.inside(e.path, allowed) else { refuse("fora das pastas permitidas"); continue }
            let parent = u.deletingLastPathComponent()
            guard parent.resolvingSymlinksInPath().path != depotReal else { refuse("é a própria pasta global"); continue }
            guard (try? fm.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType == .typeDirectory else { refuse("não é mais uma pasta real"); continue }
            guard LinkOps.isDirectory(global) else { refuse("a skill não existe na pasta global"); continue }
            let a: String?, b: String?
            do { a = try GitTree.sha(of: u); b = try GitTree.sha(of: global) } catch { refuse("não foi possível comparar o conteúdo: \(error)"); continue }
            guard let a, let b, a == b else { refuse("deixou de ser idêntica à da pasta global"); continue }
            let inTrash: URL
            do { inTrash = try AppTrash.move(u, reason: "cópia de \(e.dir) trocada por atalho", root: trash) } catch { refuse(error.localizedDescription); continue }
            let step = LinkStep(kind: .create, path: e.path, target: LinkOps.relative(from: parent, to: global), expectedOld: nil)
            let r = LinkOps.apply(LinkPlan(steps: [step]), allowed: allowed, depot: depot)
            guard r.applied == [step] else {
                // atalho nao criado: a pasta volta AGORA (nada fica sem a skill)
                do { try fm.moveItem(at: inTrash, to: u) } catch { refuse("atalho não criado E a pasta ficou no lixo do app (\(inTrash.path)): \(error)"); continue }
                refuse("atalho não criado (\(r.refused.first?.why.explanation ?? "?")); a pasta foi devolvida"); continue
            }
            // sem registro no banco o "Desfazer ultimo" nao acharia o caminho de volta: falhou -> desfaz AGORA (atalho sai, pasta volta)
            do {
                try recordRecovery(kind: "trash-copy", skill: e.dir, source: e.path, dest: inTrash.path, result: "applied", batch: batch)
                try recordLinkResult(r.applied, batch: batch)
            } catch {
                _ = LinkOps.undo(r.applied, allowed: allowed, depot: depot)
                do { try AppTrash.restore(from: e.path, dest: inTrash.path, root: trash) }
                catch { refuse("histórico não gravado e a pasta ficou no lixo do app (\(inTrash.path)); o diário trash/journal.jsonl tem o caminho"); continue }
                refuse("histórico não gravado (\(error)); nada mudou"); continue
            }
            res.converted += 1
        }
        return res
    }
}
