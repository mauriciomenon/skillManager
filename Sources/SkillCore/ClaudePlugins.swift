import Foundation

/// O que o Claude Code REALMENTE carrega dentro de `~/.claude/plugins` (antes o app lia tudo e mostrava a mesma skill 4 vezes,
/// inclusive da lixeira). Regras vistas no disco:
/// - `.trash`, `.bucket-*` e qualquer pasta oculta: nunca.
/// - `marketplaces/`: codigo-fonte das lojas, nao e carregado.
/// - `cache/`: so os `installPath` de `installed_plugins.json`. Arquivo ausente/invalido = nao filtra (ilegivel != vazio).
/// - `synced/<bucket>/<id>[~gN]`: varias geracoes do mesmo plugin; a ATUAL e a que tem `<entrada>.meta.json` ao lado.
///   Se nenhuma geracao do id tem meta, todas ficam (nao ha como saber qual vale).
struct ClaudePlugins {
    let bases: [String]
    let installed: [String]?

    init(base: URL) {
        self.bases = [base.standardizedFileURL.path, base.resolvingSymlinksInPath().path]   // /var e /private/var: os dois
        let file = base.appendingPathComponent("installed_plugins.json")
        if let data = try? Data(contentsOf: file),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let plugins = obj["plugins"] as? [String: Any] {
            installed = plugins.values.compactMap { $0 as? [[String: Any]] }.flatMap { $0 }.compactMap { ($0["installPath"] as? String).map { URL(fileURLWithPath: $0).standardizedFileURL.path } }
        } else { installed = nil }
    }

    /// false = pode pular a pasta inteira (nada dentro dela e carregado pelo Claude).
    func mayContainActive(_ u: URL) -> Bool {
        let p = u.standardizedFileURL.path
        guard let base = bases.first(where: { p.hasPrefix($0 + "/") }) else { return true }
        let comps = p.dropFirst(base.count + 1).split(separator: "/").map(String.init)
        guard let first = comps.first else { return true }
        if comps.contains(where: { $0.hasPrefix(".") }) { return false }
        switch first {
        case "marketplaces": return false
        case "cache":
            guard let installed else { return true }
            // compara RELATIVO a pasta de plugins (o installPath pode vir com /var e o disco com /private/var)
            let rel = comps.joined(separator: "/")
            let inst = installed.compactMap { i in bases.first(where: { i.hasPrefix($0 + "/") }).map { String(i.dropFirst($0.count + 1)) } }
            // ancestral de um plugin instalado (ainda descendo) OU dentro dele
            return inst.contains { $0 == rel || $0.hasPrefix(rel + "/") || rel.hasPrefix($0 + "/") }
        case "synced":
            guard comps.count >= 3 else { return true }
            let entry = comps[2]
            let bucket = URL(fileURLWithPath: base).appendingPathComponent("synced/\(comps[1])")
            let fm = FileManager.default
            if fm.fileExists(atPath: bucket.appendingPathComponent(entry + ".meta.json").path) { return true }
            let id = String(entry.split(separator: "~").first ?? Substring(entry))
            // balde ilegivel = [] = MANTEM o item (devolve true): o erro nunca some com uma skill, so deixa de podar
            let siblings = (try? fm.contentsOfDirectory(atPath: bucket.path)) ?? []
            return !siblings.contains { $0.hasSuffix(".meta.json") && ($0 == id + ".meta.json" || $0.hasPrefix(id + "~")) }
        default: return true
        }
    }
}
