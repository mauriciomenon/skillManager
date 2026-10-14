import Foundation

/// Grade global skill x ferramenta: o estado de cada celula e o que fazer para chegar ao estado que o usuario marcou.
/// Puro (sem disco): o app aplica pelos caminhos que ja existem -- links via `planToolLinks` (com aprovacao e desfazer) e
/// config via `ToolConfig.setClaudeOff`/`setCodexOff` (com backup).
public enum ToolGrid {
    public enum Cell: String, Sendable { case active, configOff, absent, misplaced }

    /// Familia de config que o app sabe editar: "claude-code" (settings.json) ou "codex" (config.toml; vale para codex e codex-home).
    public static func configFamily(_ tool: String) -> String? {
        tool.hasPrefix("claude-code") ? "claude-code" : tool.hasPrefix("codex") ? "codex" : nil
    }

    public static func cell(_ i: CatalogItem, _ tool: String) -> Cell {
        guard i.harnesses.contains(tool) else { return .absent }
        if i.configOff.contains(tool) { return .configOff }
        return i.misplacedTools.contains(tool) ? .misplaced : .active
    }

    public static func isOn(_ i: CatalogItem, _ tool: String) -> Bool { [.active, .misplaced].contains(cell(i, tool)) }

    public struct Plan: Equatable, Sendable {
        /// Por item (chave = `CatalogItem.key`): ferramentas para criar/remover atalho.
        public var links: [String: (add: Set<String>, remove: Set<String>)] = [:]
        /// Por familia de config: chaves de itens para desligar / religar.
        public var configOff: [String: Set<String>] = [:], configOn: [String: Set<String>] = [:]
        public var refused: [String] = []
        public init() {}
        public var isEmpty: Bool { links.isEmpty && configOff.isEmpty && configOn.isEmpty }
        public var count: Int { links.values.reduce(0) { $0 + $1.add.count + $1.remove.count } + configOff.values.reduce(0) { $0 + $1.count } + configOn.values.reduce(0) { $0 + $1.count } }
        public static func == (a: Plan, b: Plan) -> Bool {
            a.configOff == b.configOff && a.configOn == b.configOn && a.refused == b.refused
                && a.links.mapValues { [$0.add, $0.remove] } == b.links.mapValues { [$0.add, $0.remove] }
        }
    }

    /// `wanted[itemKey][tool]` = estado marcado. `direct` = ferramentas que leem a pasta global direto (nao ha atalho delas).
    public static func plan(_ items: [CatalogItem], wanted: [String: [String: Bool]], direct: Set<String>) -> Plan {
        var p = Plan()
        for i in items {
            guard let w = wanted[i.key] else { continue }
            for (t, on) in w.sorted(by: { $0.key < $1.key }) where on != isOn(i, t) {
                let fam = configFamily(t)
                if on {
                    // restricao vale ANTES de tudo, inclusive para religar na config
                    if let only = i.restrictedTo, !only.contains(String(t.split(separator: ":").first ?? Substring(t))) {
                        p.refused.append("\(i.name) → \(t): fora da restrição"); continue
                    }
                    if i.configOff.contains(t), let fam { p.configOn[fam, default: []].insert(i.key); continue }
                    if direct.contains(t) || !i.inDepot || i.broken {
                        p.refused.append("\(i.name) → \(t): só dá para ligar skills da pasta global, em ferramentas com pasta própria"); continue
                    }
                    p.links[i.key, default: ([], [])].add.insert(t)
                } else {
                    if i.isProtected { p.refused.append("\(i.name) → \(t): protegida"); continue }
                    if direct.contains(t) || i.kind == .plugin {
                        if let fam { p.configOff[fam, default: []].insert(i.key) }
                        else { p.refused.append("\(i.name) → \(t): a ferramenta lê a pasta global direto e não tem config por skill") }
                        continue
                    }
                    p.links[i.key, default: ([], [])].remove.insert(t)
                }
            }
        }
        return p
    }
}
