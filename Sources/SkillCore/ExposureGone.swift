import Foundation

/// Skill que SAIU de uma ferramenta entre dois scans: pasta ou atalho apagado fora do app (a mao, por outro app, por acidente).
/// Na maior parte das vezes a mudanca e valida, mas pode ser acidente ou um app intrometido: o app so AVISA e o usuario decide.
/// "Lembrar como retirada" grava em `tool_exclusion`, e o "Tirar de novo" passa a valer se o `skills update` recolocar a skill la;
/// "Dispensar" so apaga o aviso. So pastas PROPRIAS da ferramenta, so skills puras, so escopo global: o que vive na pasta global
/// (ferramentas universais) sai junto com a skill, e isso e desinstalar, nao tirar de uma ferramenta.
public struct GoneExposure: Sendable, Hashable, Identifiable {
    public var id: String { "\(kind.rawValue)/\(dir)/\(tool)" }
    public let dir: String, kind: SkillKind, tool: String, path: String, goneAt: String
    /// Pasta da pasta global que o atalho apontava. Diferente de `dir` = alias: Recolocar nao sabe refazer o nome e nao se oferece.
    public var target: String = ""
    public var isAlias: Bool { !target.isEmpty && target != dir }
}

extension Database {
    /// Chamado pelo `ingest`, na MESMA transacao e ANTES de trocar as exposicoes (le as antigas, compara com `new`).
    func recordGoneExposures(_ new: [Exposure], infos: [SkillInfo], now: String) throws {
        func key(_ kind: String, _ dir: String, _ tool: String) -> String { "\(kind)/\(dir)/\(tool)" }
        let present = Set(new.filter { $0.scope == "global" }.map { key($0.kind.rawValue, $0.skillDir, $0.tool) })
        // pasta da ferramenta ainda existe (vazia conta: a ultima skill saiu); nao basta "ainda tem skill"
        func rootAlive(_ path: String) -> Bool {
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: URL(fileURLWithPath: path).deletingLastPathComponent().path, isDirectory: &isDir) && isDir.boolValue
        }
        // A skill continua existindo em algum lugar (sumiu de tudo = desinstalada). So skill PURA conta: um plugin homonimo nao a mantem viva.
        let liveDirs = Set(infos.filter { $0.realPath != nil && $0.kind == .pure }.map(\.dirName))
            .union(new.filter { $0.realPath != nil && $0.kind == .pure }.map(\.targetDir))
        let excluded = Set(try query("SELECT dir_name, kind, tool FROM tool_exclusion").compactMap { r -> String? in
            guard let d = r["dir_name"]?.string, let k = r["kind"]?.string, let t = r["tool"]?.string else { return nil }
            return key(k, d, t)
        })
        var compat: [String: [String]] = [:]
        for r in try query("SELECT skill_name, kind, tools FROM skill_compat") {
            if let n = r["skill_name"]?.string, let k = r["kind"]?.string, let t = r["tools"]?.string { compat["\(k)/\(n)"] = t.split(separator: ",").map(String.init) }
        }
        // O aviso perde o sentido quando: a skill VOLTOU para a ferramenta; a ferramenta inteira sumiu (o Recolocar nao teria onde por
        // o atalho); a skill foi desinstalada de tudo; o usuario ja a lembrou como retirada; ou a regra "so estas ferramentas" a exclui.
        for r in try query("SELECT dir_name, kind, tool, path, target_dir FROM exposure_gone") {
            guard let d = r["dir_name"]?.string, let k = r["kind"]?.string, let t = r["tool"]?.string else { continue }
            let alive = r["path"]?.string.map(rootAlive) ?? false
            let target = (r["target_dir"]?.string).flatMap { $0.isEmpty ? nil : $0 } ?? d
            let restricted = (compat["\(k)/\(d)"] ?? compat["\(k)/\(target)"]).map { !$0.contains(String(t.split(separator: ":").first ?? Substring(t))) } ?? false
            if present.contains(key(k, d, t)) || !alive || !liveDirs.contains(target) || excluded.contains(key(k, d, t)) || restricted {
                try exec("DELETE FROM exposure_gone WHERE dir_name=? AND kind=? AND tool=?", [.text(d), .text(k), .text(t)])
            }
        }
        let depots = Set(try query("SELECT path FROM exposure WHERE tool='agents'").compactMap {
            $0["path"]?.string.map { URL(fileURLWithPath: $0).deletingLastPathComponent().resolvingSymlinksInPath().path }
        })
        // Saida feita PELO APP (desfazer de um "ligar", remover atalho, mandar ao lixo do app) nao e mudanca de fora: o diario explica.
        // So o que o app fez DESDE O SCAN ANTERIOR (o diario guarda a hora): um caminho que ele tirou ha semanas nao esconde uma
        // retirada nova feita por outro app. Mesmo segundo conta (>=): mascarar a mais e inofensivo.
        let since = try query("SELECT MAX(ts) AS t FROM stat_snapshot WHERE ts < ?", [.text(now)]).first?["t"]?.string ?? ""
        let byApp = Set(try query("""
            SELECT evidence AS p FROM recovery_history WHERE ts >= ? AND ((kind='link-create' AND result='undone') OR (kind='link-remove' AND result='applied'))
            UNION SELECT source_path AS p FROM recovery_history WHERE ts >= ? AND (kind LIKE 'trash-%' OR kind='keep-cli') AND result='applied'
            """, [.text(since), .text(since)]).compactMap { $0["p"]?.string })
        for r in try query("SELECT skill_dir, target_dir, tool, path FROM exposure WHERE scope='global' AND kind='pure' AND real_path IS NOT NULL AND tool<>'agents'") {
            guard let d = r["skill_dir"]?.string, let t = r["tool"]?.string, let p = r["path"]?.string else { continue }
            let target = r["target_dir"]?.string ?? d
            guard !present.contains(key("pure", d, t)), !byApp.contains(p), rootAlive(p), liveDirs.contains(target), !excluded.contains(key("pure", d, t)) else { continue }
            // fora da regra "so estas ferramentas": sair dali e a regra funcionando, nao algo a perguntar
            if let only = compat["pure/\(d)"] ?? compat["pure/\(target)"], !only.contains(String(t.split(separator: ":").first ?? Substring(t))) { continue }
            if depots.contains(URL(fileURLWithPath: p).deletingLastPathComponent().resolvingSymlinksInPath().path) { continue }
            try exec("INSERT OR IGNORE INTO exposure_gone(dir_name,kind,tool,path,gone_at,target_dir) VALUES(?,?,?,?,?,?)",
                     [.text(d), .text("pure"), .text(t), .text(p), .text(now), .text(target)])
        }
    }

    public func goneExposures() throws -> [GoneExposure] {
        try query("SELECT dir_name, kind, tool, path, gone_at, target_dir FROM exposure_gone ORDER BY gone_at DESC, dir_name, tool").compactMap { r in
            guard let d = r["dir_name"]?.string, let t = r["tool"]?.string, let p = r["path"]?.string else { return nil }
            return GoneExposure(dir: d, kind: SkillKind(rawValue: r["kind"]?.string ?? "pure") ?? .pure, tool: t, path: p, goneAt: r["gone_at"]?.string ?? "",
                                target: r["target_dir"]?.string ?? "")
        }
    }

    /// "Recolocar" (foi acidente ou app intrometido): atalho da pasta global de volta na ferramenta, pelo plano de sempre (aprovacao,
    /// revalidacao, desfazer). Nunca recria copia: sem a pasta na pasta global, o conteudo so existia ali e o passo e recusado.
    /// O aviso some sozinho no proximo scan, quando a skill aparece de novo na ferramenta.
    public func planReplaceGone(_ gone: [GoneExposure], lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> (plan: LinkPlan, items: [CatalogItem]) {
        try withAllowedRoots(lock: lock, home: home) {
            let depot = try catalog().filter(\.inDepot)
            var plan = LinkPlan(), items: [CatalogItem] = [], seen = Set<String>()
            for g in gone {
                guard !g.isAlias, let i = depot.first(where: { $0.dir == g.dir && $0.kind == g.kind }) else {   // alias: o nome mudaria
                    plan.refused.append(.init(path: g.path, why: .targetMissing)); continue
                }
                let p = try planToolLinks(i, add: [g.tool], remove: [], lock: lock, home: home)
                let steps = p.steps.filter { seen.insert(Self.canonicalLinkKey($0.path)).inserted }
                plan.steps += steps
                plan.refused += p.refused
                // nem passo nem recusa (ferramenta sem raiz conhecida): o botao nao pode "aplicar" nada em silencio
                if p.steps.isEmpty && p.refused.isEmpty { plan.refused.append(.init(path: g.path, why: .outsideAllowedRoots)) }
                if !items.contains(where: { $0.id == i.id }) { items.append(i) }
            }
            return (plan, items)
        }
    }

    /// Versoes guardadas no lixo do app antes do `skills update`: entram no diario (nao no "Desfazer ultimo"), para o scan seguinte
    /// nao acusar como "saiu por fora" uma pasta que o proprio app moveu e que o comando nao pode devolver.
    public func recordKept(_ moved: [(from: String, dest: String)]) throws {
        try transaction {
            for m in moved {
                try recordRecovery(kind: "keep-cli", skill: URL(fileURLWithPath: m.from).lastPathComponent, source: m.from, dest: m.dest, result: "applied")
            }
        }
    }

    /// Decisao do usuario: `remember` = lembrar como retirada (vale para o "Tirar de novo"); senao so dispensa o aviso.
    public func resolveGone(_ items: [GoneExposure], remember: Bool) throws {
        try transaction {
            for g in items {
                if remember { try setExcluded(g.dir, kind: g.kind, tools: [g.tool], true) }
                try exec("DELETE FROM exposure_gone WHERE dir_name=? AND kind=? AND tool=?", [.text(g.dir), .text(g.kind.rawValue), .text(g.tool)])
            }
        }
    }
}
