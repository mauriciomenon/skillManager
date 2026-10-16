import Foundation

/// Gestao de exposicao por SYMLINK: o mecanismo padrao que o proprio `skills` usa. O app so cria/troca/remove LINKS; pasta real
/// nunca e removida nem sobrescrita aqui (isso e dado do usuario). Tudo e PLANEJADO primeiro (sem tocar no disco), mostrado ao
/// usuario, e so entao aplicado; cada passo e REVALIDADO contra o disco no momento de aplicar e tem inverso (desfazer).
public struct LinkStep: Equatable, Sendable {
    public enum Kind: String, Sendable { case create, remove, replace }
    public let kind: Kind
    public let path: String        // onde o link vive
    public let target: String?     // para onde deve apontar (create/replace)
    public let expectedOld: String? // destino atual esperado (remove/replace): se mudou desde o plano, o passo e recusado

    /// Passo que desfaz este.
    public var inverse: LinkStep {
        switch kind {
        case .create: LinkStep(kind: .remove, path: path, target: nil, expectedOld: target)
        case .remove: LinkStep(kind: .create, path: path, target: expectedOld, expectedOld: nil)
        case .replace: LinkStep(kind: .replace, path: path, target: expectedOld, expectedOld: target)
        }
    }
}

public struct LinkRefusal: Equatable, Sendable {
    public enum Why: String, Sendable {
        case notASymlink          // pasta/arquivo REAL: nunca tocado
        case outsideAllowedRoots  // fora das raizes conhecidas/aprovadas
        case targetMissing        // o destino (no deposito) nao existe: nao ha para onde apontar
        case rootIsAlias          // a raiz inteira e um symlink (ex.: ~/.claude/skills -> deposito): criar la seria criar no deposito
        case readsDepotDirectly   // a ferramenta le o deposito diretamente: nao ha link para remover (so mover a skill do deposito)
        case exists               // ja existe algo no caminho
        case changedSincePlan     // o disco mudou entre planejar e aplicar
        case sharedWithAllowedTool // o mesmo link e usado por uma ferramenta PERMITIDA: remover tiraria a skill dela tambem
        case protected            // skill protegida pelo usuario: nenhuma acao a tira
        case outsideRestriction   // a skill e restrita a outras ferramentas (skill_compat)
        case denied               // o sistema recusou (permissao, disco so leitura): antes virava "ja existe"/"mudou" (revisao 10, Grok 11)
    }
    public let path: String
    public let why: Why
}

public extension LinkRefusal.Why {
    /// Motivo em linguagem de gente (o enum cru nao diz ao usuario o que fazer).
    var explanation: String {
        switch self {
        case .notASymlink: "é uma pasta de verdade, não um atalho: o app não mexe sem você pedir"
        case .outsideAllowedRoots: "fora das pastas conhecidas ou aprovadas"
        case .targetMissing: "a skill não existe mais na pasta global (~/.agents/skills)"
        case .rootIsAlias: "a pasta da ferramenta é, ela toda, um atalho para a pasta global"
        case .readsDepotDirectly: "a ferramenta lê a pasta global direto: não existe atalho dela para remover"
        case .exists: "já existe algo nesse caminho"
        case .changedSincePlan: "o disco mudou desde o plano; reabra a ação"
        case .sharedWithAllowedTool: "uma ferramenta permitida usa este mesmo atalho: removê-lo tiraria a skill dela também"
        case .protected: "skill protegida: libere a proteção no painel dela antes"
        case .outsideRestriction: "fora da restrição desta skill (mude a restrição antes de ligar aqui)"
        case .denied: "o macOS recusou a mudança (sem permissão na pasta ou disco só leitura)"
        }
    }
}

public struct LinkPlan: Equatable, Sendable {
    public var steps: [LinkStep] = []
    public var refused: [LinkRefusal] = []
    public var isEmpty: Bool { steps.isEmpty }
    public init(steps: [LinkStep] = [], refused: [LinkRefusal] = []) { self.steps = steps; self.refused = refused }
}

public enum LinkOps {
    // MARK: Planejamento (puro: so le o disco)

    /// Conserta links QUEBRADOS cujo nome existe no deposito (aponta de volta). Sem skill correspondente no deposito => recusado
    /// (`targetMissing`): remover um link quebrado e decisao do usuario (`planRemove`), nao automatica.
    public static func planRepairBroken(_ exposures: [Exposure], depot: URL, allowed: [Root]) -> LinkPlan {
        var plan = LinkPlan()
        for e in exposures where e.realPath == nil && e.mode == "symlink" {
            guard inside(e.path, allowed) else { plan.refused.append(.init(path: e.path, why: .outsideAllowedRoots)); continue }
            let old = try? FileManager.default.destinationOfSymbolicLink(atPath: e.path)
            guard let old else { plan.refused.append(.init(path: e.path, why: .notASymlink)); continue }
            let target = depot.appendingPathComponent(e.skillDir)
            guard isDirectory(target) else { plan.refused.append(.init(path: e.path, why: .targetMissing)); continue }
            plan.steps.append(.init(kind: .replace, path: e.path, target: relative(from: URL(fileURLWithPath: e.path).deletingLastPathComponent(), to: target), expectedOld: old))
        }
        return plan
    }

    /// Remove LINKS (por exemplo exposicoes indevidas de uma skill restrita). Pasta real => `notASymlink`. Ferramenta que le o
    /// deposito direto => `readsDepotDirectly` (nao existe link dela para remover).
    public static func planRemove(_ exposures: [Exposure], depot: URL, allowed: [Root]) -> LinkPlan {
        var plan = LinkPlan()
        let depotPath = depot.resolvingSymlinksInPath().path
        for e in exposures {
            let parent = URL(fileURLWithPath: e.path).deletingLastPathComponent().resolvingSymlinksInPath().path
            if parent == depotPath { plan.refused.append(.init(path: e.path, why: .readsDepotDirectly)); continue }
            guard inside(e.path, allowed) else { plan.refused.append(.init(path: e.path, why: .outsideAllowedRoots)); continue }
            guard let old = try? FileManager.default.destinationOfSymbolicLink(atPath: e.path) else { plan.refused.append(.init(path: e.path, why: .notASymlink)); continue }
            plan.steps.append(.init(kind: .remove, path: e.path, target: nil, expectedOld: old))
        }
        return plan
    }

    /// Expoe `skillDir` do deposito em raizes de ferramentas por symlink RELATIVO (o estilo que o proprio CLI usa).
    public static func planExpose(skillDir: String, depot: URL, roots: [Root]) -> LinkPlan {
        var plan = LinkPlan()
        // O nome vira CAMINHO dentro de cada raiz: uma pasta so (sem separador, sem `..`, sem ponto inicial).
        guard Restore.safeName(skillDir) else { plan.refused.append(.init(path: skillDir, why: .outsideAllowedRoots)); return plan }
        let target = depot.appendingPathComponent(skillDir)
        let depotReal = depot.resolvingSymlinksInPath().path
        for r in roots {
            let path = r.url.appendingPathComponent(skillDir).path
            let isRootLink = (try? r.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            if r.url.resolvingSymlinksInPath().path == depotReal || isRootLink { plan.refused.append(.init(path: path, why: .rootIsAlias)); continue }
            guard isDirectory(target) else { plan.refused.append(.init(path: path, why: .targetMissing)); continue }
            if (try? FileManager.default.attributesOfItem(atPath: path)) != nil { plan.refused.append(.init(path: path, why: .exists)); continue }
            plan.steps.append(.init(kind: .create, path: path, target: relative(from: r.url, to: target), expectedOld: nil))
        }
        return plan
    }

    // MARK: Aplicacao (revalida cada passo; nunca toca em algo que nao seja symlink)

    public struct Result: Equatable, Sendable { public var applied: [LinkStep] = []; public var refused: [LinkRefusal] = [] }

    /// Motivo de uma chamada POSIX que acabou de falhar: permissao/disco so leitura e `.denied`; o resto, o motivo de sempre.
    /// Ler `errno` LOGO depois da chamada (antes de qualquer outra chamada de sistema).
    static func denied(or fallback: LinkRefusal.Why) -> LinkRefusal.Why {
        [EACCES, EPERM, EROFS].contains(errno) ? .denied : fallback
    }

    /// Aplica os passos, revalidando contra o disco. `allowed` e checado DE NOVO aqui (o plano pode ter vindo de outro lugar).
    public static func apply(_ plan: LinkPlan, allowed: [Root], depot: URL) -> Result {
        let fm = FileManager.default
        let depotReal = depot.resolvingSymlinksInPath().path
        var res = Result(applied: [], refused: plan.refused)
        for s in plan.steps {
            func refuse(_ w: LinkRefusal.Why) { res.refused.append(.init(path: s.path, why: w)) }
            guard inside(s.path, allowed) else { refuse(.outsideAllowedRoots); continue }
            // O plano pode vir de qualquer lugar: as regras de seguranca valem DE NOVO na aplicacao.
            let parentURL = URL(fileURLWithPath: s.path).deletingLastPathComponent()
            if parentURL.resolvingSymlinksInPath().path == depotReal { refuse(.readsDepotDirectly); continue }   // raiz que e (alias do) deposito
            if s.kind != .remove {
                // o destino do link tem de resolver para UMA pasta direta do deposito (nunca para fora, nunca para outro lugar)
                // Link relativo resolve a partir da pasta FISICA do link (como o sistema faz): pasta da ferramenta atras de atalho
                // (dotfiles/stow) recusava um link certo. E so a PASTA do destino precisa ser o deposito: a skill pode ser ela
                // propria um atalho (skill local em desenvolvimento) -- resolver o ultimo componente a jogava "para fora" (caca de 15/10).
                guard let t = s.target, !t.isEmpty,
                      case let dest = URL(fileURLWithPath: t, relativeTo: parentURL.resolvingSymlinksInPath()).standardizedFileURL,
                      dest.deletingLastPathComponent().resolvingSymlinksInPath().path == depotReal, isDirectory(dest) else { refuse(.targetMissing); continue }
            }
            let current = try? fm.destinationOfSymbolicLink(atPath: s.path)          // nil = nao e symlink (ou nao existe)
            let existsAtAll = (try? fm.attributesOfItem(atPath: s.path)) != nil
            // Chamadas POSIX diretas, nunca `removeItem` (recursivo): se o link virou pasta real na janela entre a checagem e a acao,
            // `unlink` FALHA em diretorio e `rename` de link sobre pasta tambem; o dado do usuario nao e tocado.
            switch s.kind {
            case .create:
                guard let target = s.target, !target.isEmpty else { refuse(.targetMissing); continue }
                guard !existsAtAll else { refuse(.exists); continue }
                guard symlink(target, s.path) == 0 else { refuse(denied(or: .exists)); continue }   // EEXIST se apareceu algo no meio
            case .remove:
                guard let current else { refuse(existsAtAll ? .notASymlink : .changedSincePlan); continue }
                guard current == s.expectedOld else { refuse(.changedSincePlan); continue }
                guard unlink(s.path) == 0 else { refuse(denied(or: .changedSincePlan)); continue }
            case .replace:
                guard let target = s.target, !target.isEmpty else { refuse(.targetMissing); continue }
                guard let current else { refuse(existsAtAll ? .notASymlink : .changedSincePlan); continue }
                guard current == s.expectedOld else { refuse(.changedSincePlan); continue }
                // cria o link novo com nome temporario e troca por rename ATOMICO: nunca ha instante sem link, e se algo der errado
                // o link antigo continua la (e o passo nao entra em `applied`, entao nada fica "meio desfeito").
                let tmp = s.path + ".sm-\(UUID().uuidString.prefix(8))"
                guard symlink(target, tmp) == 0 else { refuse(denied(or: .changedSincePlan)); continue }
                guard rename(tmp, s.path) == 0 else { let w = denied(or: .changedSincePlan); unlink(tmp); refuse(w); continue }
            }
            res.applied.append(s)
        }
        return res
    }

    /// Desfaz o que foi aplicado (ordem inversa). Cada inverso tambem e revalidado.
    /// O inverso de um passo que apontava para um destino QUEBRADO (reparo de link) recria o apontamento original, que nao resolve para o
    /// deposito: por isso o desfazer relaxa so a checagem de destino, nao as de raiz permitida/alias/revalidacao.
    public static func undo(_ applied: [LinkStep], allowed: [Root], depot: URL) -> Result {
        var res = Result()
        for s in applied.reversed() {
            let inv = s.inverse
            if inv.kind == .remove { let r = apply(LinkPlan(steps: [inv]), allowed: allowed, depot: depot); res.applied += r.applied; res.refused += r.refused; continue }
            // create/replace de volta ao destino ANTERIOR (pode ser um link quebrado): so symlink(2)/rename atomico, mesmas revalidacoes de raiz
            guard inside(inv.path, allowed), let t = inv.target, !t.isEmpty else { res.refused.append(.init(path: inv.path, why: .outsideAllowedRoots)); continue }
            // Se a raiz virou alias do deposito DEPOIS de aplicar, desfazer criaria o link dentro do deposito: mesma regra do `apply`.
            if URL(fileURLWithPath: inv.path).deletingLastPathComponent().resolvingSymlinksInPath().path == depot.resolvingSymlinksInPath().path {
                res.refused.append(.init(path: inv.path, why: .readsDepotDirectly)); continue
            }
            let cur = try? FileManager.default.destinationOfSymbolicLink(atPath: inv.path)
            if inv.kind == .create {
                guard (try? FileManager.default.attributesOfItem(atPath: inv.path)) == nil else { res.refused.append(.init(path: inv.path, why: .exists)); continue }
                guard symlink(t, inv.path) == 0 else { res.refused.append(.init(path: inv.path, why: denied(or: .exists))); continue }
            } else {
                guard cur != nil, cur == inv.expectedOld else { res.refused.append(.init(path: inv.path, why: .changedSincePlan)); continue }
                let tmp = inv.path + ".sm-\(UUID().uuidString.prefix(8))"
                guard symlink(t, tmp) == 0, rename(tmp, inv.path) == 0 else { let w = denied(or: .changedSincePlan); unlink(tmp); res.refused.append(.init(path: inv.path, why: w)); continue }
            }
            res.applied.append(inv)
        }
        return res
    }

    // MARK: Utilidades

    static func isDirectory(_ u: URL) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
    }

    /// `path` mora DIRETAMENTE dentro de uma raiz permitida (comparando o PAI resolvido; o item em si pode ser um link).
    static func inside(_ path: String, _ roots: [Root]) -> Bool {
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().resolvingSymlinksInPath().path
        return roots.contains { $0.url.resolvingSymlinksInPath().path == parent }
    }

    /// Caminho relativo de `dir` ate `target` (ex.: `../../.agents/skills/x`), como os links que o proprio CLI cria.
    static func relative(from dir: URL, to target: URL) -> String {
        // so a PASTA do alvo e resolvida: `~/.agents/skills/x` que e atalho para `~/code/x` continua `…/.agents/skills/x`
        let a = dir.resolvingSymlinksInPath().pathComponents
        let b = target.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents + [target.lastPathComponent]
        var i = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        return (Array(repeating: "..", count: a.count - i) + b[i...]).joined(separator: "/")
    }
}
