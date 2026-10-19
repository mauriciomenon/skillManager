import Foundation

/// Skill que SAIU de uma ferramenta entre dois scans: pasta ou atalho apagado fora do app (a mao, por outro app, por acidente).
/// Na maior parte das vezes a mudanca e valida, mas pode ser acidente ou um app intrometido: o app so AVISA e o usuario decide.
/// "Lembrar como retirada" grava em `tool_exclusion`, e o "Tirar de novo" passa a valer se o `skills update` recolocar a skill la;
/// "Dispensar" so apaga o aviso. So pastas PROPRIAS da ferramenta, so skills puras, so escopo global: o que vive na pasta global
/// (ferramentas universais) sai junto com a skill, e isso e desinstalar, nao tirar de uma ferramenta.
public struct GoneExposure: Sendable, Hashable, Identifiable {
    public var id: String { "\(kind.rawValue)/\(dir)/\(tool)" }
    public let dir: String, kind: SkillKind, tool: String, path: String, goneAt: String
}

extension Database {
    /// Chamado pelo `ingest`, na MESMA transacao e ANTES de trocar as exposicoes (le as antigas, compara com `new`).
    func recordGoneExposures(_ new: [Exposure], infos: [SkillInfo], now: String) throws {
        func key(_ kind: String, _ dir: String, _ tool: String) -> String { "\(kind)/\(dir)/\(tool)" }
        let present = Set(new.filter { $0.scope == "global" }.map { key($0.kind.rawValue, $0.skillDir, $0.tool) })
        // voltou para a ferramenta: o aviso perde o sentido
        for r in try query("SELECT dir_name, kind, tool FROM exposure_gone") {
            guard let d = r["dir_name"]?.string, let k = r["kind"]?.string, let t = r["tool"]?.string, present.contains(key(k, d, t)) else { continue }
            try exec("DELETE FROM exposure_gone WHERE dir_name=? AND kind=? AND tool=?", [.text(d), .text(k), .text(t)])
        }
        // A ferramenta continua sendo vista (raiz sumida inteira = ferramenta desinstalada, nao "tirou uma skill") e a skill continua
        // existindo em algum lugar (sumiu de tudo = desinstalada).
        let liveTools = Set(new.map(\.tool))
        let liveDirs = Set(infos.filter { $0.realPath != nil }.map(\.dirName)).union(new.filter { $0.realPath != nil }.map(\.targetDir))
        let excluded = Set(try query("SELECT dir_name, kind, tool FROM tool_exclusion").compactMap { r -> String? in
            guard let d = r["dir_name"]?.string, let k = r["kind"]?.string, let t = r["tool"]?.string else { return nil }
            return key(k, d, t)
        })
        var compat: [String: [String]] = [:]
        for r in try query("SELECT skill_name, kind, tools FROM skill_compat") {
            if let n = r["skill_name"]?.string, let k = r["kind"]?.string, let t = r["tools"]?.string { compat["\(k)/\(n)"] = t.split(separator: ",").map(String.init) }
        }
        let depots = Set(try query("SELECT path FROM exposure WHERE tool='agents'").compactMap {
            $0["path"]?.string.map { URL(fileURLWithPath: $0).deletingLastPathComponent().resolvingSymlinksInPath().path }
        })
        for r in try query("SELECT skill_dir, target_dir, tool, path FROM exposure WHERE scope='global' AND kind='pure' AND real_path IS NOT NULL AND tool<>'agents'") {
            guard let d = r["skill_dir"]?.string, let t = r["tool"]?.string, let p = r["path"]?.string else { continue }
            let target = r["target_dir"]?.string ?? d
            guard !present.contains(key("pure", d, t)), liveTools.contains(t), liveDirs.contains(target), !excluded.contains(key("pure", d, t)) else { continue }
            // fora da regra "so estas ferramentas": sair dali e a regra funcionando, nao algo a perguntar
            if let only = compat["pure/\(d)"], !only.contains(String(t.split(separator: ":").first ?? Substring(t))) { continue }
            if depots.contains(URL(fileURLWithPath: p).deletingLastPathComponent().resolvingSymlinksInPath().path) { continue }
            try exec("INSERT OR IGNORE INTO exposure_gone(dir_name,kind,tool,path,gone_at) VALUES(?,?,?,?,?)",
                     [.text(d), .text("pure"), .text(t), .text(p), .text(now)])
        }
    }

    public func goneExposures() throws -> [GoneExposure] {
        try query("SELECT dir_name, kind, tool, path, gone_at FROM exposure_gone ORDER BY gone_at DESC, dir_name, tool").compactMap { r in
            guard let d = r["dir_name"]?.string, let t = r["tool"]?.string, let p = r["path"]?.string else { return nil }
            return GoneExposure(dir: d, kind: SkillKind(rawValue: r["kind"]?.string ?? "pure") ?? .pure, tool: t, path: p, goneAt: r["gone_at"]?.string ?? "")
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
