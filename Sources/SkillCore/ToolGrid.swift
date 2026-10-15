import Foundation

/// Grade global skill x ferramenta: o estado de cada celula e o que fazer para chegar ao estado que o usuario marcou.
/// Puro (sem disco): o app aplica pelos caminhos que ja existem -- links via `planToolLinks` (com aprovacao e desfazer) e
/// config via `ToolConfig.setClaudeOff`/`setCodexOff` (com backup).
public enum ToolGrid {
    public enum Cell: String, Sendable { case active, configOff, absent, misplaced }

    /// Familia de config que o app sabe editar: "claude-code" (settings.json), "codex" (config.toml; vale para codex e codex-home)
    /// ou uma de `ToolConfig.jsonFamilies` (settings JSON por nome).
    public static func configFamily(_ tool: String) -> String? {
        if tool.hasPrefix("claude-code") { return "claude-code" }
        if tool.hasPrefix("codex") { return "codex" }
        return ToolConfig.jsonFamilies.first { tool.hasPrefix($0.family) }?.family
    }
    /// Todas as familias, na ordem da interface.
    public static var configFamilies: [String] { ["claude-code", "codex"] + ToolConfig.jsonFamilies.map(\.family) }

    public static func cell(_ i: CatalogItem, _ tool: String) -> Cell {
        guard i.harnesses.contains(tool) else { return .absent }
        if i.configOff.contains(tool) { return .configOff }
        return i.misplacedTools.contains(tool) ? .misplaced : .active
    }

    public static func isOn(_ i: CatalogItem, _ tool: String) -> Bool { [.active, .misplaced].contains(cell(i, tool)) }

    /// Estado que o usuario MARCA numa celula. Clique: ligada -> desligada na config -> removida -> ligada (pedido do usuario em 14/10:
    /// desligar antes, remover so no clique seguinte).
    public enum Want: String, Sendable, Equatable { case on, off, removed }
    public static func want(_ c: Cell) -> Want { switch c { case .active, .misplaced: .on; case .configOff: .off; case .absent: .removed } }
    public static func next(_ w: Want) -> Want { w == .on ? .off : w == .off ? .removed : .on }

    public struct Plan: Equatable, Sendable {
        /// Por item (chave = `CatalogItem.key`): ferramentas para CRIAR atalho.
        public var links: [String: Set<String>] = [:]
        /// Por familia de config: chaves de itens para desligar / religar (religar tambem limpa a linha quando a skill e removida).
        public var configOff: [String: Set<String>] = [:], configOn: [String: Set<String>] = [:]
        /// Por ferramenta: pastas de skill a REMOVER dela (atalho sai; copia/pasta propria vai para o lixo do app, com diario e desfazer).
        public var removals: [String: Set<String>] = [:]
        public var refused: [String] = []
        public init() {}
        public var isEmpty: Bool { links.isEmpty && configOff.isEmpty && configOn.isEmpty && removals.isEmpty }
        public var count: Int { [links, configOff, configOn, removals].reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }
    }

    /// `wanted[itemKey][tool]` = estado marcado. `direct` = ferramentas que leem a pasta global direto (nao ha atalho delas).
    public static func plan(_ items: [CatalogItem], wanted: [String: [String: Want]], direct: Set<String>) -> Plan {
        var p = Plan()
        for i in items {
            guard let w = wanted[i.key] else { continue }
            for (t, to) in w.sorted(by: { $0.key < $1.key }) {
                let from = want(cell(i, t))
                guard to != from else { continue }
                let fam = configFamily(t)
                func refuse(_ why: String) { p.refused.append("\(i.name) → \(t): \(why)") }
                switch to {
                case .on:
                    // restricao vale ANTES de tudo, inclusive para religar na config
                    if let only = i.restrictedTo, !only.contains(String(t.split(separator: ":").first ?? Substring(t))) { refuse("fora da restrição"); continue }
                    if from == .off { if let fam { p.configOn[fam, default: []].insert(i.key) }; continue }
                    if direct.contains(t) || !i.inDepot || i.broken { refuse("só dá para ligar skills da pasta global, em ferramentas com pasta própria"); continue }
                    p.links[i.key, default: []].insert(t)
                case .off:
                    if i.isProtected { refuse("protegida"); continue }
                    if from == .removed { refuse("a ferramenta não vê a skill: ligue antes"); continue }
                    guard let fam else { refuse("o app ainda não edita a config desta ferramenta (remova no próximo clique)"); continue }
                    p.configOff[fam, default: []].insert(i.key)
                case .removed:
                    if i.isProtected { refuse("protegida"); continue }
                    if direct.contains(t) { refuse("lê a pasta global direto: tirar só dela é impossível, só desligar na config"); continue }
                    if i.kind == .plugin { refuse("skill de plugin: a pasta é do plugin (desligue na config ou o plugin)"); continue }
                    // a remocao acha a pasta pelo NOME no escopo global: com projeto, tiraria outra skill global de mesmo nome
                    // ponytail: recusa tambem quem esta no global E num projeto; aceitar quando a remocao for por caminho
                    if !i.projects.isEmpty { refuse("está em projeto: use “Tirar deste projeto…” (a grade só tira do global)"); continue }
                    // a linha de "desligada" na config FICA: religar antes de remover deixaria a skill LIGADA se a remocao fosse
                    // recusada (revisao 10); sem a pasta ela nao pesa, e se um `skills update` a trouxer de volta ela volta desligada
                    p.removals[t, default: []].insert(i.dir)
                }
            }
        }
        return p
    }
}
