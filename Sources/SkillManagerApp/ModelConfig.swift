import SwiftUI
import AppKit
import SkillCore

/// Model: config por skill nas ferramentas (Claude settings.json, Codex config.toml) e plugins do Claude.
extension Model {
    // MARK: Config das ferramentas (movido de Model.swift; propriedades guardadas ficaram la)
    // MARK: Entradas por skill na config da ferramenta (Codex config.toml, Claude settings.json)
    func loadConfigRefs() async {
        let claudeSees = Set(items.filter { $0.harnesses.contains("claude-code") }.flatMap { [$0.dir, $0.name] })
        var seen: [String: Set<String>] = [:]
        for f in ToolConfig.jsonFamilies { seen[f.family] = Set(seenBy(items, f.family).flatMap { [$0.dir, $0.name] }) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let projects = approvedFolders.filter { $0.kind == .project }.map(\.path)   // config de projeto: so de projeto aprovado
        // Cada fonte por si: um settings.json do Claude ilegivel nao pode descartar o que foi lido do Gemini/OpenCode/... (antes um
        // `try` unico jogava tudo fora e, na primeira abertura, tudo parecia "ligado" -- caca de 15/10).
        configReadGen += 1
        let mine = configReadGen
        let (r, p, j) = await Task.detached {
            (Result { try ToolConfig.refs(home: home, claudeSkills: claudeSees, projects: projects) },
             Result { try ToolConfig.disabledPluginRoots(home: home) },
             ToolConfig.jsonRefs(home: home, seen: seen, projects: projects))
        }.value
        guard mine == configReadGen else { return }   // outra leitura comecou depois desta: a dela e a que vale
        var errors: [String] = []
        var fresh = j.refs
        switch r {   // Claude/Codex ilegivel: dizer, e MANTER o ultimo estado lido deles (vazio faria tudo parecer "ligado")
        case .success(let x): fresh += x
        case .failure(let e): errors.append("Claude/Codex: \(e)"); fresh += configRefs.filter { $0.family == nil }
        }
        switch p {
        case .success(let x): disabledPluginRoots = x
        case .failure(let e): errors.append("plugins do Claude: \(e)")
        }
        // JSON ilegivel (ex.: com comentarios) de UMA ferramenta: mantem o ultimo estado lido so dela; as outras seguem
        // leitura parcial (global ok, projeto ilegivel): o que foi relido agora vence; o antigo so entra se nao repete o id
        let ids = Set(fresh.map(\.id))
        let kept = configRefs.filter { ($0.family.map { j.failed[$0] != nil } ?? false) && !ids.contains($0.id) }
        configRefs = fresh + kept; configRefsError = errors.isEmpty ? nil : errors.joined(separator: "; "); jsonConfigErrors = j.failed
        setItems(items)
    }
    /// Nomes desligados no Claude Code (`skillOverrides` = "off").
    var claudeOff: Set<String> { ToolConfig.claudeOffKeys(configRefs) }   // so a global; as de projeto ficam em isProjectConfigOff

    /// Acao DIRETA (painel, aba Skills, menu): desligar vira a "ultima acao" que o Desfazer religa; religar tira do lote o que religou.
    private func recordDirect(_ r: ConfigOffResult, family: String, off: Bool, project: String? = nil) {
        guard !r.items.isEmpty else { return }
        if off { var b = ConfigBatch(configOnly: true); b.record(family, r, project: project); lastConfigBatch = b; return }
        if let project { lastConfigBatch.projects?[project]?[family]?.subtract(r.items.map(\.key)); return }
        switch family {
        case "claude-code": lastConfigBatch.claude.subtract(r.items.map(\.name))
        case "codex": lastBatchCodexOff.subtract(r.items.map(\.key))
        default: lastConfigBatch.json?[family]?.subtract(r.items.map(\.key))
        }
    }

    /// Porta UNICA de edicao de config por skill. Serializada (`configWriter`): duas edicoes do mesmo arquivo nunca se atropelam.
    /// Devolve as skills que DE FATO mudaram (vazio = nada mudou), para o desfazer e a grade so registrarem o que aconteceu, e os
    /// SKILL.md que o Codex gravou (vao para `ConfigBatch.codexFiles`; no retorno, nao num campo compartilhado entre chamadas).
    /// Protegida nunca e desligada (religar continua livre). A mensagem e ACRESCENTADA a barra de estado (nao apaga a anterior).
    typealias ConfigOffResult = (items: [CatalogItem], codexFiles: Set<String>)
    @discardableResult
    /// `project`: raiz de projeto aprovado = edita a config DO PROJETO (so familias JSON com `project`); o estado global nao conta.
    func applyConfigOff(_ targets: [CatalogItem], family: String, off: Bool, onlyCodexFiles: Set<String>? = nil, project: String? = nil) async -> ConfigOffResult {
        let codex = family == "codex", claude = family == "claude-code", json = ToolConfig.jsonFamily(family)
        let name = Self.configName(family)
        guard codex || claude || json != nil else { return ([], []) }
        // Codex/pi/Hermes/OpenClaw: o app nao edita config de projeto deles (pi: `.pi/settings.json` fica de fora, ver ToolConfigJSON).
        // Claude sim: `.claude/settings.local.json` do projeto (ToolConfig.setClaudeOff).
        if let project, json?.project == nil, !claude {
            note("\(name): o app não edita config de projeto desta ferramenta (\(URL(fileURLWithPath: project).lastPathComponent)); só a global")
            return ([], [])
        }
        let projectFile = claude ? ".claude/settings.local.json" : json?.project
        let file = project.flatMap { p in projectFile.map { "\($0) de \(URL(fileURLWithPath: p).lastPathComponent)" } } ?? Self.configFile(family)
        let refs = configRefs
        let isOff: (CatalogItem) -> Bool = { i in project.map { self.isProjectConfigOff(i, family, project: $0) } ?? self.isConfigOff(i, family) }
        // so TRANSICOES reais (desligar o que esta ligado / religar o que esta desligado): o desfazer nao pode religar o que ja estava
        // desligado antes; religar respeita a restricao (skill so do Claude nao volta no Codex)
        let allowed: (CatalogItem) -> Bool = { i in i.restrictedTo.map { $0.contains(family) } ?? true }
        var pick = targets.filter { (!codex || !$0.broken) && (!off || !$0.isProtected) && isOff($0) != off && (off || allowed($0)) }
        // Religar no Claude pela CAUSA: tira o override pelo nome E pela pasta; desligada pelo PLUGIN nao volta editando skillOverrides
        let offKeys = ToolConfig.claudeOffKeys(configRefs)
        let cause = { (i: CatalogItem) in ToolConfig.claudeOffCause(i, offKeys: offKeys, disabledPluginRoots: self.disabledPluginRoots) }
        let byPlugin = !claude || off || project != nil ? [] : pick.filter { cause($0).plugin }
        pick.removeAll { i in byPlugin.contains { $0.id == i.id } }
        // Copilot: pasta em `ignoredSkillsLocations` e so leitura; religar pelo nome nao a traria de volta
        let byLocation = family != "github-copilot" || off || project != nil ? [] : pick.filter { ToolConfig.ignoredByLocation($0, refs: refs) }
        pick.removeAll { i in byLocation.contains { $0.id == i.id } }
        let skipped = targets.count - pick.count - byPlugin.count - byLocation.count
        var msg: [String] = skipped > 0 ? ["\(skipped) skill(s) ficaram como estavam no \(name) (já estavam assim, protegidas, restritas ou sem pasta)"] : []
        if !byPlugin.isEmpty { msg.append("\(byPlugin.count) skill(s) seguem desligadas: o plugin delas está desligado (religue o plugin na aba Plugins)") }
        if !byLocation.isEmpty { msg.append("\(byLocation.count) skill(s) seguem desligadas: a pasta está em ignoredSkillsLocations (edite ~/.copilot/settings.json à mão)") }
        defer { if !msg.isEmpty { note(msg.joined(separator: "; ")) } }
        guard !pick.isEmpty else { return ([], []) }
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("tool-configs"))   // configs: restauraveis com diff em Historico e backups (P-17)
        let home = FileManager.default.homeDirectoryForCurrentUser
        // Codex: um bloco por COPIA que ele ve (item agrupa global + projeto); gravar so `key` deixaria a outra carregando, e
        // gravar a copia que so o Claude ve deixaria entrada orfa no config.toml
        // e so as copias que MUDAM (desligar pula a ja desligada a mao; o desfazer religa so o que a leva desligou)
        // religar pela CAUSA: tira o nome E a pasta (Claude: chaves de override; JSON: entradas da lista)
        // pi desliga por caminho (`ToolConfig.offKey`); as outras pelo nome
        let names = off ? Set(pick.map { i in json.map { ToolConfig.offKey(i, family: $0, home: home) } ?? i.name })
            // so as chaves da CAUSA (o nome entra so se e a causa): tirar o nome sempre religava tambem uma homonima desligada a mao
            : Set(pick.flatMap { i -> [String] in
                let keys: Set<String>
                if !claude { keys = ToolConfig.jsonOffCause(i, family: family, refs: refs, project: project) }
                else if let project { keys = ToolConfig.claudeOffKeys(refs, project: project).intersection([i.name, i.dir]) }
                else { keys = cause(i).keys }
                return keys.isEmpty ? [i.name] : Array(keys)
            })
        let files = ToolConfig.codexFiles(copies: pick.flatMap(\.codexCopies), off: off, refs: refs, only: onlyCodexFiles)
        if codex && files.isEmpty { return ([], []) }
        do {
            try await configWriter.run {
                if codex { try ToolConfig.setCodexOff(files, off: off, home: home, backup: backup) }
                else if let json { try ToolConfig.setJSONOff(names, off: off, family: json, home: home, backup: backup, project: project.map { URL(fileURLWithPath: $0) }) }
                else { try ToolConfig.setClaudeOff(names, off: off, home: home, backup: backup, project: project.map { URL(fileURLWithPath: $0) }) }
            }
        } catch {
            msg.append("\(file) do \(name) não alterado: \(error)")
            await loadConfigRefs()
            return ([], [])
        }
        msg.append("\(pick.count) skill(s) \(off ? "desligada(s)" : "religada(s)") no \(name) (\(file); backup feito antes). Reinicie o \(name) para valer.")
        await logSafely("info", "\(family) \(off ? "off" : "on")\(project.map { " (projeto \($0))" } ?? ""): \(names.sorted().joined(separator: ", "))")
        await loadConfigRefs()
        return (pick, codex && off ? files : [])
    }
    /// Acrescenta a barra de estado sem apagar o que outra acao acabou de dizer.
    func note(_ s: String) { status = status.isEmpty || status == s ? s : status + " · " + s }
    /// Skills que a config desliga numa ferramenta.
    func isConfigOff(_ i: CatalogItem, _ tool: String) -> Bool { i.configOff.contains { $0.hasPrefix(Self.configFamily(tool) ?? tool) } }
    /// Ferramentas cuja config o app sabe editar: Claude (settings.json), Codex (config.toml; codex e codex-home) e as JSON por nome.
    static func configFamily(_ tool: String) -> String? { ToolGrid.configFamily(tool) }
    static var configFamilies: [String] { ToolGrid.configFamilies }
    static func configName(_ family: String) -> String {
        family == "codex" ? "Codex" : family == "claude-code" ? "Claude" : ToolConfig.jsonFamily(family)?.name ?? family
    }
    static func configFile(_ family: String) -> String {
        family == "codex" ? "config.toml" : family == "claude-code" ? "settings.json" : ToolConfig.jsonFamily(family).map { URL(fileURLWithPath: $0.file).lastPathComponent } ?? "config"
    }
    /// So as que essa ferramenta enxerga (desligar o que ela nem ve viraria "entrada orfa" na config).
    func seenBy(_ items: [CatalogItem], _ family: String) -> [CatalogItem] { items.filter { $0.harnesses.contains { $0.hasPrefix(family) } } }
    /// Desliga/religa SO nessa ferramenta (config dela, com backup). Nao mexe em pasta, link, lock nem outras ferramentas.
    func setConfigOff(_ targets: [CatalogItem], family: String, off: Bool, project: String? = nil) {
        let t = seenBy(targets, family)
        Task { recordDirect(await applyConfigOff(t, family: family, off: off, project: project), family: family, off: off, project: project) }
    }
    /// Desligada na config DESTE projeto (familia JSON com config de projeto). Independe do estado global (`configOff`).
    func isProjectConfigOff(_ i: CatalogItem, _ family: String, project: String) -> Bool {
        if family == "claude-code" { return !ToolConfig.claudeOffKeys(configRefs, project: project).intersection([i.name, i.dir]).isEmpty }
        return !ToolConfig.jsonOffCause(i, family: family, refs: configRefs, project: project).isEmpty
    }

    // MARK: Plugins do Claude (`enabledPlugins`)
    func loadClaudePlugins() async {
        let home = FileManager.default.homeDirectoryForCurrentUser
        do {
            claudePlugins = try await Task.detached { () -> [(id: String, enabled: Bool)] in
                let ids = try ToolConfig.installedClaudePlugins(home: home)
                let f = ToolConfig.claudeFile(home: home)
                let state = FileManager.default.fileExists(atPath: f.path) ? try ToolConfig.claudePlugins(String(contentsOf: f, encoding: .utf8)) : [:]
                return Set(ids).union(state.keys).sorted().map { ($0, state[$0] ?? false) }
            }.value
        } catch { claudePlugins = []; status = "plugins do Claude ilegíveis: \(error)" }
    }
    func setClaudePlugins(_ changes: [String: Bool]) {
        guard !changes.isEmpty else { return }
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("tool-configs"))   // configs: restauraveis com diff em Historico e backups (P-17)
        let home = FileManager.default.homeDirectoryForCurrentUser
        Task {
            do {
                try await configWriter.run { try ToolConfig.setClaudePlugins(changes, home: home, backup: backup) }
                let on = changes.filter(\.value).count, off = changes.count - on
                note("plugins do Claude: \(on) ligado(s), \(off) desligado(s) (settings.json; backup feito antes). Reinicie o Claude Code para valer.")
                await logSafely("info", "claude plugins: " + changes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))
            } catch { note("settings.json do Claude não alterado: \(error)") }
            await loadClaudePlugins(); await loadConfigRefs()   // skills dos plugins desligados saem das contagens/grade
        }
    }

    func cleanConfigRefs(_ refs: [ConfigRef]) {
        guard !refs.isEmpty else { return }
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("tool-configs"))   // configs: restauraveis com diff em Historico e backups (P-17)
        Task {
            do {
                let n = try await configWriter.run { try ToolConfig.clean(refs, backup: backup) }   // o que DE FATO saiu
                note("\(n) entrada(s) removida(s) da config (backup feito antes)")
                await logSafely("info", "config: removidas \(refs.map(\.key).joined(separator: ", "))")
            } catch { note("config não alterada: \(error)") }
            await loadConfigRefs()
        }
    }

    /// `onlySelected`: limita as skills as que estao selecionadas na lista.
    func openToolRemoval(tool: String, onlySelected: Bool) {
        guard let db else { return }
        let dirs: Set<String>? = onlySelected ? Set(selectedItems.map(\.dir)) : nil
        Task {
            do { removingFromTool = ToolRemovalBox(plan: try await db.toolRemovalPlan(tool: tool, dirs: dirs), scoped: onlySelected) }
            catch { status = "não foi possível planejar: \(error)" }
        }
    }

    /// Lembra onde o usuario tirou (atalho/copia/pasta incluidos no plano): um `skills update` depois recria e o app avisa.
    /// Chamar DEPOIS do rescan: so marca onde a ferramenta de fato deixou de ver a skill (recusada nao vira "tirada").
    func rememberRemoval(_ p: ToolRemovalPlan, include: Set<ToolRemovalPlan.Action>) async throws {
        guard let db else { return }
        for dir in Set(p.entries.filter { include.contains($0.action) && $0.action.applicable }.map(\.dir)) where !toolsSeeing(dir, .pure).contains(p.tool) {
            try await db.setExcluded(dir, kind: .pure, tools: [p.tool], true)
        }
    }

}
