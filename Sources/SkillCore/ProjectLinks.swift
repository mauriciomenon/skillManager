import Foundation

/// STATUS 10: acoes por PROJETO aprovado. Ligar = atalho para a pasta global em cada pasta de skills que o projeto JA tem
/// (`<proj>/.claude/skills`, `<proj>/.agents/skills`...; o app nao cria a pasta da ferramenta). Tirar = remove so ATALHOS do projeto;
/// copia real de projeto e escolha do usuario (CLAUDE.md 3c) e nunca e tocada. Plano para aprovar; aplicar via `applyLinks` (desfazer).
public extension Database {
    enum ProjectLinkError: Error, Equatable { case notApproved(String), notInDepot(String) }

    func projectLinkPlan(dir: String, project: String, add: Bool, restrictedTo: [String]? = nil, lock: LockFile = .standard()) throws -> LinkPlan {
        guard try approvedRoots().projects.contains(project) else { throw ProjectLinkError.notApproved(project) }
        if add {
            guard LinkOps.isDirectory(lock.skillsDir.appendingPathComponent(dir)) else { throw ProjectLinkError.notInDepot(dir) }
            // ferramentas "universais" dividem `.agents/skills`: um atalho por CAMINHO; a restricao da skill vale por ferramenta
            var seen = Set<String>(), roots: [Root] = []
            for r in Harnesses.projectRoots(URL(fileURLWithPath: project)) where restrictedTo.map({ $0.contains(r.tool) }) ?? true {
                if seen.insert(r.url.resolvingSymlinksInPath().path).inserted { roots.append(r) }
            }
            return LinkOps.planExpose(skillDir: dir, depot: lock.skillsDir, roots: roots)
        }
        if try protectedDirs().contains(dir) { return LinkPlan(refused: [.init(path: dir, why: .protected)]) }
        let ex = try query("SELECT * FROM exposure WHERE scope = 'project' AND project_root = ? AND skill_dir = ?", [.text(project), .text(dir)])
            .compactMap(Self.exposure)
        return LinkOps.planRemove(Self.uniqueByPath(ex), depot: lock.skillsDir, allowed: try allowedRoots(lock: lock))
    }
}
