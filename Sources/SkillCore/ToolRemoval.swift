import Foundation

/// Tirar skills de UMA ferramenta, do jeito certo para cada tipo de instalacao (descoberto no sandbox: `skills remove -a` apaga a pasta
/// global e o lock, entao NAO serve para isso):
///  - symlink para a pasta global  -> remove so o LINK (a skill continua instalada para as outras ferramentas);
///  - copia identica               -> Lixeira (recuperavel);
///  - pasta propria da ferramenta  -> Lixeira, so se o usuario marcar (e conteudo dela);
///  - link quebrado                -> remove o link;
///  - ferramenta que le a pasta global direto (universal) -> NAO ha o que desmarcar por skill.
public struct ToolRemovalPlan: Sendable {
    public enum Action: String, Sendable, CaseIterable { case removeLink, removeBrokenLink, trashCopy, trashOwnFolder, cannot
        public var label: String {
            switch self {
            case .removeLink: "Remover o atalho (a skill continua instalada para as outras ferramentas)"
            case .removeBrokenLink: "Remover atalho quebrado"
            case .trashCopy: "Mover a cópia para o lixo do app (é idêntica à da pasta global; dá para devolver)"
            case .trashOwnFolder: "Mover a pasta própria da ferramenta para o lixo do app (dá para devolver)"
            case .cannot: "Não dá para tirar só desta ferramenta"
            }
        }
        /// Pode ser aplicada pelo app (o resto so e informado).
        public var applicable: Bool { self != .cannot }
    }
    public struct Entry: Identifiable, Sendable, Equatable {
        public var id: String { path }
        public let dir: String
        public let path: String
        public let action: Action
        public let detail: String
    }
    public let tool: String
    public var entries: [Entry]
    public func entries(_ a: Action) -> [Entry] { entries.filter { $0.action == a } }
}

public extension Database {
    /// Plano (somente leitura) para `tool`, opcionalmente limitado a `dirs` (so as skills selecionadas). Escopo GLOBAL: projeto e outro assunto.
    func toolRemovalPlan(tool: String, dirs: Set<String>? = nil, lock: LockFile = .standard()) throws -> ToolRemovalPlan {
        let depot = lock.skillsDir.resolvingSymlinksInPath().path
        var out: [ToolRemovalPlan.Entry] = []
        let rows = try query("SELECT * FROM exposure WHERE tool = ? AND scope = 'global' ORDER BY skill_dir, path", [.text(tool)])
        let protected = try protectedDirs()
        // pasta real -> outras ferramentas que tambem a leem (ex.: ~/.bob/skills atalho para ~/.augment/skills): tirar de uma tiraria das duas
        var sharers: [String: Set<String>] = [:]
        for o in try query("SELECT * FROM exposure WHERE tool != ? AND scope = 'global'", [.text(tool)]).compactMap(Self.exposure) {
            sharers[URL(fileURLWithPath: o.path).deletingLastPathComponent().resolvingSymlinksInPath().path, default: []].insert(o.tool)
        }
        for e in rows.compactMap(Self.exposure) {
            if let dirs, !dirs.contains(e.skillDir) { continue }
            if protected.contains(e.skillDir) {
                out.append(.init(dir: e.skillDir, path: e.path, action: .cannot, detail: "skill protegida: libere a proteção no painel dela antes")); continue
            }
            let parent = URL(fileURLWithPath: e.path).deletingLastPathComponent().resolvingSymlinksInPath().path
            func entry(_ a: ToolRemovalPlan.Action, _ d: String) -> ToolRemovalPlan.Entry { .init(dir: e.skillDir, path: e.path, action: a, detail: d) }
            if parent == depot { out.append(entry(.cannot, "esta ferramenta lê a pasta global direto: não existe atalho dela para remover")); continue }
            if let others = sharers[parent], !others.isEmpty {
                out.append(entry(.cannot, "a pasta é a mesma de \(others.sorted().joined(separator: ", ")): tirar daqui tiraria de lá também")); continue
            }
            // Skill de PLUGIN: a pasta pertence ao plugin. Mandar para a Lixeira quebra o plugin e a atualizacao a traz de volta.
            // No Claude o jeito certo e desligar no settings.json (skillOverrides); a tela oferece isso para os `.cannot`.
            if e.kind == .plugin { out.append(entry(.cannot, "skill de plugin: a pasta é do plugin (no Claude: desligar no settings.json)")); continue }
            switch e.mode {
            case "symlink":
                if e.realPath == nil { out.append(entry(.removeBrokenLink, "aponta para uma pasta que não existe mais")) }
                else if (e.realPath ?? "").hasPrefix(depot + "/") { out.append(entry(.removeLink, "atalho para a pasta global")) }
                else { out.append(entry(.removeLink, "atalho para \(e.realPath ?? "?")")) }
            case "copy": out.append(entry(.trashCopy, "cópia idêntica à da pasta global"))
            default: out.append(entry(.trashOwnFolder, "conteúdo próprio desta ferramenta (nao existe em outro lugar)"))
            }
        }
        return ToolRemovalPlan(tool: tool, entries: out)
    }

    struct ToolRemovalResult: Sendable, Equatable { public var linksRemoved = 0, trashed = 0, refused: [String] = [] }

    /// Aplica SO as acoes que o usuario incluiu, revalidando no disco. Links: `LinkOps` (revalida, journal por lote). Lixeira: so pasta
    /// real (nunca symlink), dentro de uma raiz permitida; a COPIA tem de continuar identica a da pasta global (hash) -- se mudou, recusa.
    @discardableResult
    func applyToolRemoval(_ plan: ToolRemovalPlan, include: Set<ToolRemovalPlan.Action>, lock: LockFile = .standard(),
                          home: URL = FileManager.default.homeDirectoryForCurrentUser, batch: String = UUID().uuidString,
                          trash: URL = AppTrash.root) throws -> ToolRemovalResult {
        // `batch` compartilhado = tirar de VARIAS ferramentas numa acao so, desfeita de uma vez.
        let allowed = try allowedRoots(lock: lock, home: home)
        var res = ToolRemovalResult()
        // 1) links (reaproveita o plano revalidado do LinkOps)
        let linkEntries = plan.entries.filter { include.contains($0.action) && ($0.action == .removeLink || $0.action == .removeBrokenLink) }
        if !linkEntries.isEmpty {
            let exposures = try query("SELECT * FROM exposure WHERE tool = ? AND scope = 'global'", [.text(plan.tool)]).compactMap(Self.exposure)
                .filter { e in linkEntries.contains { $0.path == e.path } }
            let lp = LinkOps.planRemove(Self.uniqueByPath(exposures), depot: lock.skillsDir, allowed: allowed)
            let r = LinkOps.apply(lp, allowed: allowed, depot: lock.skillsDir)
            try recordLinksOrUndo(r.applied, batch: batch, allowed: allowed, depot: lock.skillsDir)
            res.linksRemoved = r.applied.count
            res.refused += (lp.refused + r.refused).map { "\($0.path): \($0.why.explanation)" }
        }
        // 2) Lixeira (recuperavel); registra origem e destino para desfazer
        let fm = FileManager.default
        let depotReal = lock.skillsDir.resolvingSymlinksInPath().path
        for e in plan.entries where include.contains(e.action) && (e.action == .trashCopy || e.action == .trashOwnFolder) {
            let u = URL(fileURLWithPath: e.path)
            guard LinkOps.inside(e.path, allowed) else { res.refused.append("\(e.path): fora das pastas permitidas"); continue }
            // revalida no disco: a raiz da ferramenta pode ter virado atalho para a pasta global depois do plano
            let real = u.resolvingSymlinksInPath().path
            guard real != depotReal, !real.hasPrefix(depotReal + "/") else { res.refused.append("\(e.path): é a própria pasta global (nada foi movido)"); continue }
            guard (try? fm.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType == .typeDirectory else { res.refused.append("\(e.path): não é uma pasta real (o app não move atalhos nem arquivos)"); continue }
            if e.action == .trashCopy {
                let global = lock.skillsDir.appendingPathComponent(e.dir)
                // erro de leitura NAO e "mudou" (revisao 10, Grok 10): diz o que houve; nos dois casos nada sai do lugar
                let a: String?, b: String?
                do { a = try GitTree.sha(of: u); b = try GitTree.sha(of: global) }
                catch { res.refused.append("\(e.path): não deu para comparar com a pasta global (\(error.localizedDescription)); nada foi movido"); continue }
                guard let a, let b, a == b else { res.refused.append("\(e.path): deixou de ser idêntica à da pasta global"); continue }
            }
            let trashed: URL
            do { trashed = try AppTrash.move(u, reason: "tirar \(e.dir) de \(plan.tool)", root: trash) } catch { res.refused.append("\(e.path): \(error.localizedDescription)"); continue }
            do { try recordRecovery(kind: "trash-\(e.action == .trashCopy ? "copy" : "own")", skill: e.dir, source: e.path, dest: trashed.path, result: "applied", batch: batch) }
            catch {
                // sem historico o "Desfazer ultimo" nao a acharia: devolve agora
                do { try AppTrash.restore(from: e.path, dest: trashed.path, root: trash); res.refused.append("\(e.path): histórico não gravado (\(error)); a pasta foi devolvida") }
                catch { res.refused.append("\(e.path): histórico não gravado e a pasta ficou no lixo do app (\(trashed.path)); use Devolver") }
                continue
            }
            res.trashed += 1
        }
        return res
    }

    /// Passos de Lixeira da ULTIMA leva (a mesma de `lastLinkBatch`): `source_path` = onde estava, `dest_path` = onde esta na Lixeira.
    func lastTrashBatch() throws -> [(id: Int64, from: String, to: String)] {
        try lastBatchRows().filter { ($0["kind"]?.string ?? "").hasPrefix("trash-") }.compactMap { r in
            guard let id = r["id"]?.int, let f = r["source_path"]?.string, let t = r["dest_path"]?.string else { return nil }
            return (id, f, t)
        }
    }

    /// Desfaz a ultima leva INTEIRA: links (como antes) e itens da Lixeira (volta so se o lugar de origem continua livre).
    func undoLastBatch(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser,
                       trash appTrash: URL = AppTrash.root) throws -> (links: Int, trash: Int, refused: Int, why: [String]) {
        let trash = try lastTrashBatch()
        let fm = FileManager.default
        // Defesa em profundidade (mesmo com o historico confiavel): so volta de DENTRO da Lixeira do usuario, e so para uma pasta permitida.
        let allowed = try allowedRoots(lock: lock, home: home)
        let trashRoot = (fm.urls(for: .trashDirectory, in: .userDomainMask).first ?? home.appendingPathComponent(".Trash")).resolvingSymlinksInPath().path
        // recuperavel = esta no lixo do app (atual) ou na Lixeira do macOS (lotes gravados antes de 14/10), ainda existe, e volta para pasta permitida
        // ja DEVOLVIDO pela aba Lixo (o diario registra o "restore"): conta como desfeito e sai da fila. Antes ficava "applied" e
        // travava o "Desfazer ultimo" nesse lote para sempre (caca de 15/10).
        let returned = Set(try AppTrash.entries(root: appTrash).filter { $0.op == "restore" }.map(\.from))
        // APAGADA do lixo (Finder): sai da fila como "lost" (decisao do usuario, 16/10, P-17), senao a leva prendia o botao para
        // sempre e as anteriores ficavam inalcancaveis. So ENOENT conta: ilegivel nao e apagado (continua tentavel).
        func deleted(_ p: String) -> Bool {
            do { _ = try fm.attributesOfItem(atPath: p); return false } catch { return (error as NSError).code == NSFileReadNoSuchFileError }
        }
        var recoverable = Set<Int64>(), stuck = Set<String>(), lost = Set<Int64>(), lostFrom = Set<String>()
        for t in trash where !returned.contains(t.to) {
            let inTrash = AppTrash.contains(t.to, root: appTrash) || URL(fileURLWithPath: t.to).resolvingSymlinksInPath().path.hasPrefix(trashRoot + "/")
            if inTrash, LinkOps.inside(t.from, allowed), fm.fileExists(atPath: t.to) { recoverable.insert(t.id) } else { stuck.insert(t.from) }
            if inTrash, deleted(t.to) { lost.insert(t.id); lostFrom.insert(t.from) }
        }
        // Par copia->atalho: o atalho so sai se a pasta pode voltar para o lugar dele; senao a ferramenta ficaria sem a skill.
        // Pasta apagada: o atalho FICA para sempre (e o unico jeito de a ferramenta ver a skill) e sai da fila junto.
        let linkSteps = try lastLinkBatch()
        try markLinkSteps(lost.sorted() + linkSteps.filter { $0.step.kind == .create && lostFrom.contains($0.step.path) }.map(\.id), result: "lost")
        let steps = linkSteps.filter { !($0.step.kind == .create && stuck.contains($0.step.path)) }
        let lr = try undoLinkSteps(steps, lock: lock, home: home)
        // motivo de cada recusa (revisao 10, Grok 5: antes so a contagem, e o usuario achava que o destino estava ocupado)
        var back = 0, why = lr.refused.map { "\(URL(fileURLWithPath: $0.path).lastPathComponent): \($0.why.explanation)" }
        // O resto recusado (ilegivel, origem ocupada, fora das pastas permitidas) continua tentavel.
        for t in trash.reversed() {
            if returned.contains(t.to) { try markLinkSteps([t.id], result: "undone"); continue }
            let name = URL(fileURLWithPath: t.from).lastPathComponent
            if lost.contains(t.id) { why.append("\(name): foi apagada do lixo do app; o atalho fica e esta ação sai do desfazer"); continue }
            guard recoverable.contains(t.id) else { why.append("\(name): não está mais no lixo do app, ou voltaria para uma pasta não permitida"); continue }
            guard (try? fm.attributesOfItem(atPath: t.from)) == nil else { why.append("\(name): já existe algo no lugar de origem"); continue }
            do {
                if AppTrash.contains(t.to, root: appTrash) { try AppTrash.restore(from: t.from, dest: t.to, root: appTrash, depot: lock.skillsDir) } else { try fm.moveItem(atPath: t.to, toPath: t.from) }
                try markLinkSteps([t.id], result: "undone"); back += 1
            } catch { why.append("\(name): \(error.localizedDescription)") }
        }
        return (lr.applied.count, back, why.count, why)
    }
}
