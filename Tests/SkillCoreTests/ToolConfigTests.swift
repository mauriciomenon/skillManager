import Foundation
import Testing
@testable import SkillCore

@Test func mainConfigsListOnlyExistingFilesAndBackUpWithoutCollision() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("mc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    for p in [".claude/settings.json", ".gemini/settings.json"] {
        let u = home.appendingPathComponent(p)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try p.write(to: u, atomically: true, encoding: .utf8)
    }
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex/config.toml"), withIntermediateDirectories: true)  // pasta, nao arquivo
    let found = ToolConfig.mainConfigs(home: home)
    #expect(found.map(\.lastPathComponent) == ["settings.json", "settings.json"])
    let snap = try Backup(root: home.appendingPathComponent("bk")).snapshot(found, reason: "tool-configs")
    // dois "settings.json" de ferramentas diferentes nao colidem no backup (o caminho e preservado)
    #expect(Set(try FileManager.default.subpathsOfDirectory(atPath: snap.path).filter { $0.hasSuffix("settings.json") }).count == 2)
}

@Test func codexRemovesOnlyTheChosenSkillBlocks() throws {
    let toml = """
    model = "x"

    [[skills.config]]
    enabled = false
    path = "/a/SKILL.md"

    [[skills.config]]
    enabled = false
    path = "/b/SKILL.md"

    [plugins."p@m"]
    enabled = true
    """
    let out = try ToolConfig.removeCodexRefs(toml, paths: ["/a/SKILL.md"])
    #expect(ToolConfig.codexRefs(out).map(\.path) == ["/b/SKILL.md"])
    #expect(out.contains("[plugins.\"p@m\"]\nenabled = true"))
    #expect(out.hasPrefix("model = \"x\"\n"))
}

@Test func claudeRemovesOverrideKeepsFormatAndValidJSON() throws {
    let json = """
    {
      "model": "opus",
      "skillOverrides": {
        "create-skill": "off",
        "keep-me": "off",
        "gone": "off"
      },
      "other": 1
    }
    """
    let out = try ToolConfig.removeClaudeOverrides(json, names: ["gone", "create-skill"])
    #expect(try ToolConfig.claudeOverrides(out) == ["keep-me": "off"])
    #expect(out.contains("    \"keep-me\": \"off\"\n  },"))          // ultima entrada sem virgula
    #expect(out.contains("\"other\": 1"))
    // linha fora do padrao: recusa em vez de adivinhar
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.removeClaudeOverrides("{\"skillOverrides\": {\"a\": \"off\"}}", names: ["a"]) }
}

@Test func claudeOffAddsAndRemovesOverridesKeepingTheRest() throws {
    let json = "{\n  \"model\": \"opus\",\n  \"skillOverrides\": {\n    \"keep\": \"off\"\n  },\n  \"x\": 1\n}\n"
    let off = try ToolConfig.addClaudeOverrides(json, names: ["humanizer", "keep"])
    #expect(try ToolConfig.claudeOverrides(off) == ["keep": "off", "humanizer": "off"])
    #expect(off.contains("\"x\": 1") && off.contains("\"model\": \"opus\""))
    let back = try ToolConfig.removeClaudeOverrides(off, names: ["humanizer"])
    #expect(try ToolConfig.claudeOverrides(back) == ["keep": "off"])
    // settings sem o bloco: cria
    let created = try ToolConfig.addClaudeOverrides("{\n  \"model\": \"opus\"\n}\n", names: ["a"])
    #expect(try ToolConfig.claudeOverrides(created) == ["a": "off"])
    #expect(created.contains("\"model\": \"opus\""))
    // `{}` numa linha so (achado no teste de tela): antes dava "Formato inesperado"
    #expect(try ToolConfig.claudeOverrides(try ToolConfig.addClaudeOverrides("{}\n", names: ["a"])) == ["a": "off"])
}

@Test func codexOffAddsAndRemovesBlocksKeepingTheRest() throws {
    let toml = "model = \"o3\"\n\n[[skills.config]]\nenabled = false\nname = \"plug:x\"\n\n[[skills.config]]\nenabled = true\npath = \"/a/SKILL.md\"\n\n[mcp]\nk = 1"
    let off = try ToolConfig.addCodexOff(toml, paths: ["/a/SKILL.md", "/b/SKILL.md"])
    #expect(ToolConfig.codexRefs(off).map(\.path) == ["/a/SKILL.md", "/b/SKILL.md"])
    #expect(ToolConfig.codexRefs(off).allSatisfy { $0.enabled == "enabled = false" })
    #expect(off.contains("model = \"o3\"") && off.contains("[mcp]\nk = 1") && off.contains("name = \"plug:x\""))
    #expect(ToolConfig.codexRefs(try ToolConfig.removeCodexRefs(off, paths: ["/b/SKILL.md"])).map(\.path) == ["/a/SKILL.md"])
    // caminho que injetaria TOML: recusado
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.addCodexOff(toml, paths: ["/x\"\n[evil]\n"]) }
    // skills.config ja escrito em outra forma: acrescentar [[skills.config]] invalidaria o TOML -> recusa
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.addCodexOff("[skills]\nconfig = []\n", paths: ["/a/SKILL.md"]) }
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.addCodexOff("skills.config = []\n", paths: ["/a/SKILL.md"]) }
}

/// Religar no Codex tira tambem o bloco gravado por um caminho de ATALHO (o Codex resolve atalhos dos dois lados).
@Test func codexOnRemovesBlocksWrittenThroughASymlink() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("cx-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let real = home.appendingPathComponent(".agents/skills/s")
    let link = home.appendingPathComponent(".codex/skills/s")
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    let backup = Backup(root: home.appendingPathComponent("bk"))
    try ToolConfig.setCodexOff([real.path + "/SKILL.md"], off: true, home: home, backup: backup)   // config.toml nem existia
    try ToolConfig.addCodexOff(try String(contentsOf: ToolConfig.codexFile(home: home), encoding: .utf8), paths: [link.path + "/SKILL.md"])
        .write(to: ToolConfig.codexFile(home: home), atomically: true, encoding: .utf8)
    #expect(ToolConfig.codexRefs(try String(contentsOf: ToolConfig.codexFile(home: home), encoding: .utf8)).count == 2)
    try ToolConfig.setCodexOff([real.path + "/SKILL.md"], off: false, home: home, backup: backup)
    #expect(ToolConfig.codexRefs(try String(contentsOf: ToolConfig.codexFile(home: home), encoding: .utf8)).isEmpty)
}

/// P-7: config nova nasce com o conteudo final (sem arquivo vazio intermediario) e nunca sobrescreve uma que surgiu no meio.
@Test func createNewNeverOverwritesAndLeavesNoTemp() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cn-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("config.toml")
    try Backup.createNew(f, Data("a".utf8))
    #expect(throws: (any Error).self) { try Backup.createNew(f, Data("b".utf8)) }
    #expect(try String(contentsOf: f, encoding: .utf8) == "a")
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["config.toml"])
}

/// Desligada na config = a ferramenta ve, mas nao carrega: sai de `activeHarnesses` e nao conta como "fora da regra".
@Test func configOffMarksClaudeByNameAndCodexByResolvedPath() {
    func item(_ n: String) -> CatalogItem {
        var i = CatalogItem(key: "/d/\(n)", name: n, kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                            health: .ok, tools: ["agents", "claude-code", "codex"], copies: 1, broken: false, restrictedTo: ["codex"])
        i.dir = n
        return i
    }
    let a = item("a"), b = item("b")
    let refs = [ConfigRef(kind: .claudeOverride, file: "s", key: "a", value: "off", orphan: false),
                ConfigRef(kind: .codexSkillPath, file: "c", key: "/d/b/SKILL.md", value: "enabled = false", orphan: false),
                ConfigRef(kind: .codexSkillPath, file: "c", key: "/d/a/SKILL.md", value: "enabled = true", orphan: false)]
    let out = ToolConfig.applyingConfigOff([a, b], refs: refs)
    #expect(out[0].configOff == ["claude-code"] && out[0].activeHarnesses == ["codex"] && out[0].misplacedTools.isEmpty)
    #expect(out[1].configOff == ["codex"] && out[1].misplacedTools == ["claude-code"])
    #expect(ToolConfig.applyingConfigOff(out, refs: []).allSatisfy { $0.configOff.isEmpty })   // idempotente: religar limpa
    // P-1: item que agrupa copia global + projeto so esta desligado no Codex com AS DUAS desligadas
    var two = item("t"); two.memberKeys = ["/d/t", "/proj/.codex/skills/t"]
    let one = [ConfigRef(kind: .codexSkillPath, file: "c", key: "/d/t/SKILL.md", value: "enabled = false", orphan: false)]
    #expect(ToolConfig.applyingConfigOff([two], refs: one)[0].configOff.isEmpty)
    let both = one + [ConfigRef(kind: .codexSkillPath, file: "c", key: "/proj/.codex/skills/t/SKILL.md", value: "enabled = false", orphan: false)]
    #expect(ToolConfig.applyingConfigOff([two], refs: both)[0].configOff == ["codex"])
    // Revisao 6 (Codex P2): a copia que SO o Claude ve nao conta -- com a unica copia do Codex desligada, o item esta desligado nele
    var mixed = item("m"); mixed.memberKeys = ["/d/m", "/home/.claude/skills/m"]; mixed.codexKeys = ["/d/m"]
    let mOff = [ConfigRef(kind: .codexSkillPath, file: "c", key: "/d/m/SKILL.md", value: "enabled = false", orphan: false)]
    #expect(ToolConfig.applyingConfigOff([mixed], refs: mOff)[0].configOff == ["codex"])
    #expect(mixed.codexCopies == ["/d/m"] && two.codexCopies == two.keys)   // sem codexKeys (montado a mao) = todas as copias
    // Revisao 6 (Codex P2): A ja desligada a mao, B ligada. Desligar grava SO B; o desfazer (only = o que a leva gravou) religa SO B.
    let preOff = [ConfigRef(kind: .codexSkillPath, file: "c", key: "/d/A/SKILL.md", value: "enabled = false", orphan: false)]
    let wrote = ToolConfig.codexFiles(copies: ["/d/A", "/d/B"], off: true, refs: preOff)
    #expect(wrote == ["/d/B/SKILL.md"])
    #expect(ToolConfig.codexFiles(copies: ["/d/A", "/d/B"], off: false, refs: preOff, only: wrote) == ["/d/B/SKILL.md"])
    #expect(ToolConfig.codexFiles(copies: ["/d/A", "/d/B"], off: false, refs: preOff) == ["/d/A/SKILL.md", "/d/B/SKILL.md"])   // religar pedido: tudo
    // skill de plugin DESLIGADO (enabledPlugins false): o Claude nao a carrega
    let plug = CatalogItem(key: "/p/cache/x/1.0/skills/s", name: "s", kind: .plugin, origin: nil, originInherited: false, verified: false, theme: nil,
                           description: "", health: .ok, tools: ["claude-code"], copies: 1, broken: false, restrictedTo: nil)
    #expect(ToolConfig.applyingConfigOff([plug], refs: [], disabledPluginRoots: ["/p/cache/x/1.0"])[0].configOff == ["claude-code"])
    #expect(ToolConfig.applyingConfigOff([plug], refs: [], disabledPluginRoots: ["/p/cache/x/1"])[0].configOff.isEmpty)   // prefixo de pasta, nao de texto
    // P-2: a causa diz TODAS as chaves (nome e pasta) e o plugin; religar tira as chaves, plugin desligado nao volta por override
    var nd = item("n"); nd.dir = "pasta-n"
    #expect(ToolConfig.claudeOffCause(nd, offKeys: ["n", "pasta-n", "outra"], disabledPluginRoots: []).keys == ["n", "pasta-n"])
    #expect(ToolConfig.claudeOffCause(plug, offKeys: [], disabledPluginRoots: ["/p/cache/x/1.0"]) == ([], true))
}

@Test func claudePluginsToggleKeepsTheRest() throws {
    let json = "{\n  \"enabledPlugins\": {\n    \"a@x\": true,\n    \"b@x\": false\n  },\n  \"model\": \"opus\"\n}\n"
    let out = try ToolConfig.setClaudePlugins(json, ["a@x": false, "c@y": true])
    #expect(try ToolConfig.claudePlugins(out) == ["a@x": false, "b@x": false, "c@y": true])
    #expect(out.contains("\"model\": \"opus\""))
    #expect(throws: ToolConfig.EditError.self) { try ToolConfig.setClaudePlugins(json, ["x\": true, \"evil": true]) }
    // sem o bloco: cria (antes dava "precisa de uma entrada por linha")
    let created = try ToolConfig.setClaudePlugins("{\n  \"model\": \"opus\"\n}\n", ["a@x": false])
    #expect(try ToolConfig.claudePlugins(created) == ["a@x": false] && created.contains("\"model\": \"opus\""))
}

@Test func refsFlagOrphansAndCleanWritesWithBackup() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("tc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let live = home.appendingPathComponent(".codex/skills/live")
    try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
    try "x".write(to: live.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    try "[[skills.config]]\nenabled = false\npath = \"\(live.path)/SKILL.md\"\n\n[[skills.config]]\nenabled = false\npath = \"/sumiu/SKILL.md\"\n"
        .write(to: ToolConfig.codexFile(home: home), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try "{\n  \"skillOverrides\": {\n    \"vive\": \"off\",\n    \"plug:morta\": \"off\"\n  }\n}\n".write(to: ToolConfig.claudeFile(home: home), atomically: true, encoding: .utf8)

    let refs = try ToolConfig.refs(home: home, claudeSkills: ["vive"])
    #expect(refs.filter(\.orphan).map(\.key).sorted() == ["/sumiu/SKILL.md", "plug:morta"])
    let backup = Backup(root: home.appendingPathComponent("bk"))
    #expect(try ToolConfig.clean(refs.filter(\.orphan), backup: backup) == 2)
    #expect(try ToolConfig.refs(home: home, claudeSkills: ["vive"]).filter(\.orphan).isEmpty)
    #expect(try ToolConfig.refs(home: home, claudeSkills: ["vive"]).count == 2)
    #expect(try backup.list().count == 2)
}

/// JSON por nome: desliga/religa sem tocar no resto; OpenCode so mexe na propria chave; JSONC e recusado intacto.
@Test func jsonFamiliesDisableReenableAndRefuseJSONC() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("js-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let backup = Backup(root: home.appendingPathComponent("bk"))
    let gemini = ToolConfig.jsonFamily("gemini-cli")!, oc = ToolConfig.jsonFamily("opencode")!, crush = ToolConfig.jsonFamily("crush")!
    func write(_ rel: String, _ s: String) throws {
        let u = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try s.write(to: u, atomically: true, encoding: .utf8)
    }
    func obj(_ rel: String) throws -> NSDictionary { try JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent(rel))) as! NSDictionary }

    try write(gemini.file, #"{"theme": "x", "skills": {"enabled": true, "disabled": ["old"]}}"#)
    try ToolConfig.setJSONOff(["pdf"], off: true, family: gemini, home: home, backup: backup)
    #expect(try obj(gemini.file).isEqual(to: ["theme": "x", "skills": ["enabled": true, "disabled": ["old", "pdf"]]]))
    let refs = ToolConfig.jsonRefs(home: home, seen: ["gemini-cli": ["pdf"]])
    #expect(refs.failed.isEmpty && refs.refs.map(\.key) == ["old", "pdf"] && refs.refs.map(\.orphan) == [true, false])
    try ToolConfig.setJSONOff(["pdf"], off: false, family: gemini, home: home, backup: backup)
    #expect(try obj(gemini.file).isEqual(to: ["theme": "x", "skills": ["enabled": true, "disabled": ["old"]]]))

    try write(oc.file, #"{"permission": {"edit": "ask", "skill": {"*": "allow", "keep": "ask"}}}"#)
    try ToolConfig.setJSONOff(["pdf"], off: true, family: oc, home: home, backup: backup)
    #expect(try obj(oc.file).isEqual(to: ["permission": ["edit": "ask", "skill": ["*": "allow", "keep": "ask", "pdf": "deny"]]]))
    try ToolConfig.setJSONOff(["pdf", "keep"], off: false, family: oc, home: home, backup: backup)   // "keep" nao e deny: fica
    #expect(try obj(oc.file).isEqual(to: ["permission": ["edit": "ask", "skill": ["*": "allow", "keep": "ask"]]]))

    try ToolConfig.setJSONOff(["a"], off: true, family: crush, home: home, backup: backup)   // arquivo ausente: nasce so com o necessario
    #expect(try obj(crush.file).isEqual(to: ["options": ["disabled_skills": ["a"]]]))

    for broken in ["{\n  \"skills\": {\"disabled\": [}\n}\n", #"{"skills": {"disabled": "pdf"}}"#] {   // ilegivel / tipo errado
        try write(gemini.file, broken)
        #expect(throws: (any Error).self) { try ToolConfig.setJSONOff(["pdf"], off: true, family: gemini, home: home, backup: backup) }
        #expect(try String(contentsOf: home.appendingPathComponent(gemini.file), encoding: .utf8) == broken)
        #expect(ToolConfig.jsonRefs(home: home, seen: [:]).failed.keys.sorted() == ["gemini-cli"])
    }
}

/// Variante de nome: so `opencode.jsonc` existe = edita ele; os dois existem = a ferramenta mescla, entao le os dois e recusa editar.
@Test func jsonFamilyFileVariants() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("jv-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let backup = Backup(root: home.appendingPathComponent("bk")), oc = ToolConfig.jsonFamily("opencode")!
    let dir = home.appendingPathComponent(".config/opencode")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let jsonc = dir.appendingPathComponent("opencode.jsonc"), json = dir.appendingPathComponent("opencode.json")
    try "{\n  // meu\n}\n".write(to: jsonc, atomically: true, encoding: .utf8)
    try ToolConfig.setJSONOff(["pdf"], off: true, family: oc, home: home, backup: backup)
    #expect(try String(contentsOf: jsonc, encoding: .utf8).contains("\"pdf\": \"deny\"") && !FileManager.default.fileExists(atPath: json.path))
    try #"{"permission": {"skill": {"x": "deny"}}}"#.write(to: json, atomically: true, encoding: .utf8)
    #expect(Set(ToolConfig.jsonRefs(home: home, seen: [:]).refs.map(\.key)) == ["pdf", "x"])
    #expect(throws: (any Error).self) { try ToolConfig.setJSONOff(["pdf"], off: false, family: oc, home: home, backup: backup) }
}

/// Edicao textual: comentarios, ordem, recuo e virgula sobrando ficam byte a byte; desligar e religar volta ao texto original.
@Test func jsonEditKeepsUserText() throws {
    let gemini = ToolConfig.jsonFamily("gemini-cli")!, droid = ToolConfig.jsonFamily("droid")!, oc = ToolConfig.jsonFamily("opencode")!
    func edit(_ s: String, _ off: Bool, _ f: JSONSkillConfig) throws -> String {
        String(decoding: try ToolConfig.editJSONOff(Data(s.utf8), names: ["pdf"], off: off, family: f), as: UTF8.self)
    }
    let src = "{\n  // tema\n  \"theme\": \"x\",\n  \"skills\": {\n    \"enabled\": true, /* fica */\n    \"disabled\": [\n      \"old\" // antiga\n    ],\n  },\n}\n"
    let off = try edit(src, true, gemini)
    #expect(off == "{\n  // tema\n  \"theme\": \"x\",\n  \"skills\": {\n    \"enabled\": true, /* fica */\n    \"disabled\": [\n      \"old\", // antiga\n      \"pdf\"\n    ],\n  },\n}\n")
    #expect(try edit(off, false, gemini) == src)
    // chave ausente: entra no fim do objeto, no recuo dos irmaos; pai ausente nasce do mesmo jeito
    #expect(try edit("{\n    \"a\": 1\n}\n", true, droid) == "{\n    \"a\": 1,\n    \"disabledSkills\": [\"pdf\"]\n}\n")
    #expect(try edit("{\n  \"theme\": \"x\"\n}\n", true, gemini) == "{\n  \"theme\": \"x\",\n  \"skills\": {\n    \"disabled\": [\"pdf\"]\n  }\n}\n")
    // OpenCode: religar tira so o "deny" e acerta as virgulas
    let oc1 = "{\n  \"permission\": {\n    \"skill\": {\n      \"*\": \"allow\",\n      \"pdf\": \"deny\"\n    }\n  }\n}\n"
    #expect(try edit(oc1, false, oc) == "{\n  \"permission\": {\n    \"skill\": {\n      \"*\": \"allow\"\n    }\n  }\n}\n")
    #expect(try edit(#"{"permission": {"skill": {"pdf": "deny", "a": "ask"}}}"#, false, oc) == #"{"permission": {"skill": {"a": "ask"}}}"#)
    #expect(try edit(#"{"permission": {"skill": {"a": "ask"}}}"#, true, oc) == #"{"permission": {"skill": {"a": "ask", "pdf": "deny"}}}"#)
}

/// YAML (Hermes/omp): desligar e religar volta ao texto exato; o que falta nasce no lugar; ambiguo e recusado sem gravar.
@Test func yamlListEditKeepsUserText() throws {
    let hermes = ToolConfig.jsonFamily("hermes-agent")!, omp = ToolConfig.jsonFamily("omp")!
    func edit(_ s: String, _ off: Bool, _ f: JSONSkillConfig, _ n: Set<String> = ["pdf"]) throws -> String {
        String(decoding: try ToolConfig.editJSONOff(Data(s.utf8), names: n, off: off, family: f), as: UTF8.self)
    }
    let src = "# topo\nmodel: x   # m\nskills:\n  platform_disabled:\n    telegram: [a]\n  disabled:\n  - old # antiga\n  # nota\n  - \"q w\"\nprompt: |\n  skills:\n  - texto\n"
    let off = try edit(src, true, hermes, ["pdf", "z-1"])
    #expect(off == "# topo\nmodel: x   # m\nskills:\n  platform_disabled:\n    telegram: [a]\n  disabled:\n  - old # antiga\n  # nota\n  - \"q w\"\n  - pdf\n  - z-1\nprompt: |\n  skills:\n  - texto\n")
    #expect(try edit(off, false, hermes, ["pdf", "z-1"]) == src)
    let flow = "skills:\n  ignoredSkills: [a, \"b\"]  # x\n  enabled: true\n"
    #expect(try edit(try edit(flow, true, omp), false, omp) == flow)
    #expect(try edit("skills:\n  disabled:\n  - pdf\nx: 1\n", false, hermes) == "skills:\n  disabled: []\nx: 1\n")
    // ausente: chave dentro do pai existente; pai ausente no fim do arquivo
    #expect(try edit("skills:\n    enabled: true\nx: 1\n", true, omp) == "skills:\n    enabled: true\n    ignoredSkills:\n    - pdf\nx: 1\n")
    #expect(try edit("x: 1", true, hermes) == "x: 1\nskills:\n  disabled:\n  - pdf\n")
    for bad in ["skills:\n\tdisabled: [a]\n", "base: &b\n  x: 1\nskills: *b\n", "skills: {disabled: [a]}\n", "skills:\n  disabled: [a]\nskills:\n  x: 1\n",
                "a: 1\n---\nskills:\n  disabled: []\n", "skills:\n  disabled:\n  - [a]\n", "skills: [a]\n"] {
        #expect(throws: (any Error).self) { try edit(bad, true, hermes) }
    }
}

/// TOML (Mistral Vibe): desligar e religar volta ao texto exato; ausente nasce antes da primeira tabela; ambiguo e recusado.
/// Revisao 8 (Devin P1): `disabled_skills.extra = [...]` faz de `disabled_skills` uma TABELA; o app gravava dentro dela.
@Test func tomlDottedSubkeyIsRefusedNotEdited() {
    let vibe = ToolConfig.jsonFamily("mistral-vibe")!
    #expect(throws: (any Error).self) { try ToolConfig.editJSONOff(Data("disabled_skills.extra = [\"a\"]\n".utf8), names: ["pdf"], off: true, family: vibe) }
}

@Test func tomlListEditKeepsUserText() throws {
    let vibe = ToolConfig.jsonFamily("mistral-vibe")!
    func edit(_ s: String, _ off: Bool) throws -> String {
        String(decoding: try ToolConfig.editJSONOff(Data(s.utf8), names: ["pdf"], off: off, family: vibe), as: UTF8.self)
    }
    let src = "# vibe\nmodel = \"x\" # m\nprompt = \"\"\"\n[nada]\n\"\"\"\ndisabled_skills = [\n  \"old\", # antiga\n  'b'\n] # fim\n\n[tools]\nx = 1\n"
    let off = try edit(src, true)
    #expect(off == "# vibe\nmodel = \"x\" # m\nprompt = \"\"\"\n[nada]\n\"\"\"\ndisabled_skills = [\n  \"old\", # antiga\n  'b',\n  \"pdf\"\n] # fim\n\n[tools]\nx = 1\n")
    #expect(try edit(off, false) == src)
    #expect(try edit("a = 1\n\n[t]\nx = 2\n", true) == "a = 1\ndisabled_skills = [\"pdf\"]\n\n[t]\nx = 2\n")
    #expect(try edit("[t]\nx = 2\n", true) == "disabled_skills = [\"pdf\"]\n[t]\nx = 2\n")
    for bad in ["[t]\ndisabled_skills = []\n", "disabled_skills = []\ndisabled_skills = [\"a\"]\n", "disabled_skills = [1]\n", "disabled_skills = \"pdf\"\n"] {
        #expect(throws: (any Error).self) { try edit(bad, true) }
    }
}

/// Copilot `ignoredSkillsLocations`: skill dentro da pasta ignorada conta como desligada no Copilot (so leitura); fora dela, nao.
@Test func copilotIgnoredLocationShowsOff() throws {
    let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("ci-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    for d in [".copilot", ".agents/skills/pdf", "outra/x"] { try FileManager.default.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true) }
    try #"{"ignoredSkillsLocations": ["~/.agents/skills"]}"#.write(to: home.appendingPathComponent(".copilot/settings.json"), atomically: true, encoding: .utf8)
    func item(_ rel: String) -> CatalogItem {
        var i = CatalogItem(key: home.appendingPathComponent(rel).path, name: "s", kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil,
                            description: "", health: .ok, tools: ["agents", "github-copilot"], copies: 1, broken: false, restrictedTo: nil)
        i.dir = URL(fileURLWithPath: rel).lastPathComponent
        return i
    }
    let r = ToolConfig.jsonRefs(home: home, seen: [:])
    #expect(r.failed.isEmpty && r.refs.map(\.kind) == [.ignoredLocation])
    let out = ToolConfig.applyingConfigOff([item(".agents/skills/pdf"), item("outra/x")], refs: r.refs)
    #expect(out.map(\.configOff) == [["github-copilot"], []])
}

/// pi: desliga pelo CAMINHO (`-<HOME>/.agents/skills/<pasta>`); religar tira so essas entradas e volta ao texto exato.
@Test func piExcludePathsKeepUserText() throws {
    let pi = ToolConfig.jsonFamily("pi")!, home = URL(fileURLWithPath: "/h")
    var i = CatalogItem(key: "/real/pdf", name: "pdf", kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                        health: .ok, tools: ["pi"], copies: 1, broken: false, restrictedTo: nil)
    i.dir = "pdf"
    let path = ToolConfig.offKey(i, family: pi, home: home)
    #expect(path == "/h/.agents/skills/pdf")
    func edit(_ s: String, _ off: Bool, _ n: Set<String> = [path]) throws -> String {
        String(decoding: try ToolConfig.editJSONOff(Data(s.utf8), names: n, off: off, family: pi), as: UTF8.self)
    }
    let src = "{\n  // pi\n  \"skills\": [\n    \"+extra\",\n    \"-~/.agents/skills/pdf\"\n  ]\n}\n"
    let off = try edit(src, true)
    #expect(off == "{\n  // pi\n  \"skills\": [\n    \"+extra\",\n    \"-~/.agents/skills/pdf\",\n    \"-/h/.agents/skills/pdf\"\n  ]\n}\n")
    let refs = ["~/.agents/skills/pdf", path, "/h/.agents/skills/outra"].map { ConfigRef(kind: .jsonOff, file: "/h/.pi/agent/settings.json", key: $0, value: "disabled", orphan: false, family: "pi") }
    let cause = ToolConfig.jsonOffCause(i, family: "pi", refs: refs)
    #expect(cause == ["~/.agents/skills/pdf", path])
    #expect(try edit(off, false, cause) == "{\n  // pi\n  \"skills\": [\n    \"+extra\"\n  ]\n}\n")
    #expect(try edit(off, false, [path]) == src)
    #expect(try edit("{\n  \"theme\": \"x\"\n}\n", true) == "{\n  \"theme\": \"x\",\n  \"skills\": [\"-/h/.agents/skills/pdf\"]\n}\n")
    #expect(throws: (any Error).self) { try edit(#"{"skills": {"a": 1}}"#, true) }
}

/// OpenClaw (JSON5): `skills.entries.<nome>.enabled = false`. Desligar e religar volta ao texto exato; os outros membros da entrada
/// ficam; o que o leitor nao entende e recusado sem gravar.
@Test func openclawJSON5EntryEnabled() throws {
    let oc = ToolConfig.jsonFamily("openclaw")!
    func edit(_ s: String, _ off: Bool) throws -> String {
        String(decoding: try ToolConfig.editJSONOff(Data(s.utf8), names: ["pdf"], off: off, family: oc), as: UTF8.self)
    }
    let src = "// openclaw\n{\n  gateway: { port: 0x1F90, r: +.5, t: 'a\"b\\'c', },\n  skills: {\n    entries: {\n      keep: { apiKey: 'k' }\n    },\n  },\n}\n"
    let off = try edit(src, true)
    #expect(off == "// openclaw\n{\n  gateway: { port: 0x1F90, r: +.5, t: 'a\"b\\'c', },\n  skills: {\n    entries: {\n      keep: { apiKey: 'k' },\n      \"pdf\": { \"enabled\": false }\n    },\n  },\n}\n")
    #expect(try edit(off, false) == src)
    // entrada com outros membros: so `enabled` entra/sai (ou troca de true para false)
    let other = "{ skills: { entries: { pdf: { apiKey: 'k' } } } }"
    #expect(try edit(other, true) == "{ skills: { entries: { pdf: { apiKey: 'k', \"enabled\": false } } } }")
    #expect(try edit(try edit(other, true), false) == other)
    #expect(try edit("{ skills: { entries: { pdf: { enabled: true, env: {} } } } }", true) == "{ skills: { entries: { pdf: { enabled: false, env: {} } } } }")
    #expect(try edit("{ skills: { entries: { pdf: { enabled: false, env: {} } } } }", false) == "{ skills: { entries: { pdf: { env: {} } } } }")
    #expect(try ToolConfig.offList(Data(try edit("{\n  a: 1\n}\n", true).utf8), oc) == ["pdf"])
    for bad in ["{ skills: { entries: { pdf: { enabled: 'no' } } } }", "{ skills: { entries: { pdf: true } } }", "{ a: '\\x41' }", "{ a: b }"] {
        #expect(throws: (any Error).self) { try edit(bad, true) }
    }
    // ilegivel: o arquivo fica byte a byte
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("oc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let file = home.appendingPathComponent(oc.file), broken = "{ skills: { entries: { pdf: { enabled: false } } }\n"
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try broken.write(to: file, atomically: true, encoding: .utf8)
    #expect(throws: (any Error).self) { try ToolConfig.setJSONOff(["pdf"], off: false, family: oc, home: home, backup: Backup(root: home.appendingPathComponent("bk"))) }
    #expect(try String(contentsOf: file, encoding: .utf8) == broken)
}

/// Config de PROJETO: desligar num projeto aprovado edita so o arquivo do projeto (a global fica como estava) e volta ao texto exato;
/// a entrada do projeto nao conta como desligada na global.
@Test func projectConfigEditsOnlyTheProjectFile() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("pj-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let home = base.appendingPathComponent("h"), proj = base.appendingPathComponent("p"), backup = Backup(root: base.appendingPathComponent("bk"))
    let gemini = ToolConfig.jsonFamily("gemini-cli")!, global = home.appendingPathComponent(gemini.file), local = proj.appendingPathComponent(".gemini/settings.json")
    for u in [global, local] { try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true) }
    let g = "{\n  \"theme\": \"x\"\n}\n", p = "{\n  // projeto\n  \"skills\": {\"disabled\": [\"a\"]}\n}\n"
    try g.write(to: global, atomically: true, encoding: .utf8)
    try p.write(to: local, atomically: true, encoding: .utf8)
    try ToolConfig.setJSONOff(["pdf"], off: true, family: gemini, home: home, backup: backup, project: proj)
    #expect(try String(contentsOf: global, encoding: .utf8) == g)
    let refs = ToolConfig.jsonRefs(home: home, seen: ["gemini-cli": ["a", "pdf"]], projects: [proj.path])
    #expect(refs.failed.isEmpty && refs.refs.map(\.key) == ["a", "pdf"] && refs.refs.allSatisfy { $0.project == proj.path })
    var i = CatalogItem(key: "/real/pdf", name: "pdf", kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                        health: .ok, tools: ["gemini-cli"], copies: 1, broken: false, restrictedTo: nil)
    i.dir = "pdf"
    #expect(ToolConfig.jsonOffCause(i, family: "gemini-cli", refs: refs.refs).isEmpty)
    #expect(ToolConfig.jsonOffCause(i, family: "gemini-cli", refs: refs.refs, project: proj.path) == ["pdf"])
    try ToolConfig.setJSONOff(["pdf"], off: false, family: gemini, home: home, backup: backup, project: proj)
    #expect(try String(contentsOf: local, encoding: .utf8) == p)
    #expect(throws: (any Error).self) { try ToolConfig.setJSONOff(["pdf"], off: true, family: ToolConfig.jsonFamily("hermes-agent")!, home: home, backup: backup, project: proj) }
}

/// Claude por projeto: desligar cria `.claude/settings.local.json` do projeto; o estado GLOBAL nao muda; religar tira de
/// cada arquivo do projeto que tem a chave (o compartilhado tambem).
@Test func claudeProjectOffWritesLocalSettingsAndKeepsGlobalState() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("cp-\(UUID().uuidString)"), proj = home.appendingPathComponent("proj")
    defer { try? fm.removeItem(at: home) }
    try fm.createDirectory(at: proj.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try Data("{\n  \"skillOverrides\": {\n    \"b\": \"off\"\n  }\n}\n".utf8).write(to: proj.appendingPathComponent(".claude/settings.json"))
    let backup = Backup(root: home.appendingPathComponent("bk"))
    try ToolConfig.setClaudeOff(["a"], off: true, home: home, backup: backup, project: proj)
    let refs = try ToolConfig.refs(home: home, claudeSkills: [], projects: [proj.path])
    #expect(ToolConfig.claudeOffKeys(refs, project: proj.path) == ["a", "b"])
    #expect(ToolConfig.claudeOffKeys(refs).isEmpty)   // global intacta
    #expect(!fm.fileExists(atPath: home.appendingPathComponent(".claude/settings.json").path))
    try ToolConfig.setClaudeOff(["a", "b"], off: false, home: home, backup: backup, project: proj)
    #expect(ToolConfig.claudeOffKeys(try ToolConfig.refs(home: home, claudeSkills: [], projects: [proj.path]), project: proj.path).isEmpty)
}

/// Caca de 15/10: o settings.json do Claude recusava `{}` (plugins), bloco vazio numa linha e CRLF, e sem arquivo dava erro cru.
@Test func claudeSettingsEditorAcceptsMinimalAndCRLFFiles() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("cs-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let file = home.appendingPathComponent(".claude/settings.json"), backup = Backup(root: home.appendingPathComponent("bk"))
    try ToolConfig.setClaudeOff(["a"], off: true, home: home, backup: backup)   // sem arquivo: cria
    #expect(try ToolConfig.claudeOverrides(String(contentsOf: file, encoding: .utf8)) == ["a": "off"])
    for t in ["{}", "{\"skillOverrides\": {}, \"enabledPlugins\": {}}\n", "{\r\n  \"model\": \"x\"\r\n}\r\n"] {
        try Data(t.utf8).write(to: file)
        try ToolConfig.setClaudeOff(["a"], off: true, home: home, backup: backup)
        try ToolConfig.setClaudePlugins(["p@m": false], home: home, backup: backup)
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        #expect((obj?["skillOverrides"] as? [String: String]) == ["a": "off"], "\(t)")
        #expect((obj?["enabledPlugins"] as? [String: Bool]) == ["p@m": false], "\(t)")
    }
}

/// Caca de 15/10: config.toml com CRLF -- `[[skills.config]]\r` nao era cabecalho; a skill parecia ligada e desligar duplicava.
@Test func codexConfigWithCRLFIsReadAndEditedInPlace() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("cx-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let file = home.appendingPathComponent(".codex/config.toml")
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("model = \"o3\"\r\n\r\n[[skills.config]]\r\npath = \"/a/SKILL.md\"\r\nenabled = false\r\n".utf8).write(to: file)
    #expect(ToolConfig.codexRefs(try String(contentsOf: file, encoding: .utf8)).map(\.path) == ["/a/SKILL.md"])
    let backup = Backup(root: home.appendingPathComponent("bk"))
    try ToolConfig.setCodexOff(["/a/SKILL.md"], off: true, home: home, backup: backup)
    let t = try String(contentsOf: file, encoding: .utf8)
    #expect(ToolConfig.codexRefs(t).count == 1 && !t.replacingOccurrences(of: "\r\n", with: "").contains("\n"))   // sem duplicar; segue CRLF
    try ToolConfig.setCodexOff(["/a/SKILL.md"], off: false, home: home, backup: backup)
    #expect(ToolConfig.codexRefs(try String(contentsOf: file, encoding: .utf8)).isEmpty)
}
