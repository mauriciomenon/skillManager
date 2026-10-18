# Como desligar UMA skill em cada ferramenta (pesquisa 2026-10-14)

Fonte: docs oficiais ou codigo-fonte publico (GitHub). Nenhum arquivo de config real do usuario foi lido (so `ls`).
Confianca: **src** = verificado no codigo - **docs** = verificado na doc oficial - **?** = nao verificado.

## Resumo

Resposta curta: **nem toda ferramenta tem um interruptor por skill.** Das 31 pesquisadas:

| Ferramenta | Arquivo (global / projeto) | Desligar uma skill | Chave | Conf. |
|---|---|---|---|---|
| Claude Code | `~/.claude/settings.json` | `"skillOverrides": {"nome": "off"}` | nome | (ja no app) |
| Codex | `~/.codex/config.toml` | `[[skills.config]] path=".../SKILL.md"` `enabled=false` | caminho | (ja no app) |
| Gemini CLI | `~/.gemini/settings.json` / `.gemini/settings.json` | `"skills": {"disabled": ["x"]}` | nome | src |
| Qwen Code | `~/.qwen/settings.json` / `.qwen/settings.json` | `"skills": {"disabled": ["x"]}` | nome | src |
| Tabnine CLI | `settings.json` (caminho nao documentado) | `"skills": {"disabled": ["x"]}` | nome | docs |
| Factory droid | `~/.factory/settings.json` / `.factory/settings.json` | `"disabledSkills": ["x"]` | nome | docs |
| Copilot CLI | `~/.copilot/settings.json` / `.github/copilot/settings(.local).json` | `"disabledSkills": ["x"]` ou `"ignoredSkillsLocations": ["/dir"]` | nome / pasta | docs |
| opencode | `~/.config/opencode/opencode.json[c]` / `opencode.json[c]` | `"permission": {"skill": {"x": "deny"}}` | nome/glob | src |
| Kilo Code | `~/.config/kilo/kilo.jsonc` / `.kilo/kilo.jsonc` | `"permission": {"skill": {"x": "deny"}}` | nome/glob | src |
| Crush | `~/.config/crush/crush.json` / `crush.json`/`.crush.json` | `"options": {"disabled_skills": ["x"]}` | nome | src |
| Hermes | `~/.hermes/config.yaml` | `skills: {disabled: [x]}` (+ `platform_disabled`) | nome | src |
| pi | `~/.pi/agent/settings.json` / `.pi/settings.json` | `"skills": ["-<caminho da skill>"]` | caminho | src |
| oh-my-pi (omp) | `~/.omp/agent/config.yml` / `.omp/config.yml` | `skills: {ignoredSkills: [x]}` | nome/glob | docs+src |
| OpenClaw | `~/.openclaw/openclaw.json` (JSON5) | `skills: {entries: {x: {enabled: false}}}` | nome/skillKey | docs |
| Mistral Vibe | `~/.vibe/config.toml` / `.vibe/config.toml` | `disabled_skills = ["x"]` | nome/glob/`re:` | src |
| Cline | **o proprio SKILL.md** (+ estado do VS Code) | frontmatter `disabled: true` | arquivo | src |
| VS Code (Copilot Chat) | banco interno do VS Code (nao e settings.json) | so pela UI | URI | src |
| Junie | nao documentado (persistido pelo CLI) | `/skills <nome> disable` | nome | docs |
| OpenHands | preferencias do servidor (`app_preferences.disabled_skills`) | so pela UI | nome | src |
| Augment (IDE) | nao documentado | modo "Disabled" na UI | - | docs |
| Zed | `settings.json` | so bloqueio parcial (ver abaixo) | caminho (regex) | src |
| Kiro | `~/.kiro/agents/*.json` | so allowlist via agente custom | caminho | docs |
| Devin CLI / Windsurf, Cursor, Roo, Kimi, Goose, Continue, Amp, Warp, Rovo Dev, Auggie CLI, Grok Build | - | **nao existe** | - | docs/src |
| Trae | - | nao verificado (doc so renderiza com JS) | - | ? |

Pontos que importam para o app:
- **Por nome, num array de settings** (Gemini, Qwen, Tabnine, droid, Copilot CLI, Crush, Hermes, Vibe): da para o app escrever com `Backup.safeEdit`, como ja faz no Claude.
- **Por caminho** (Codex, pi, Copilot `ignoredSkillsLocations`, Zed): atencao ao caminho real vs. symlink.
- **Cline grava no SKILL.md.** Se a skill e symlink para `~/.agents/skills`, desligar no Cline altera o conteudo canonico e afeta todas as ferramentas que leem esse frontmatter. O app NAO deve escrever esse campo (invariante 3f).
- **VS Code, OpenHands, Junie e Augment** guardam o estado fora de arquivo editavel: o app so pode orientar o usuario a usar a UI.
- **Sem interruptor:** a forma geral e tirar o symlink da pasta dessa ferramenta (`LinkOps`). Isso ja respeita "delegar, nao possuir".

---

## Detalhes por ferramenta

### Gemini CLI - src+docs
- Arquivos: `~/.gemini/settings.json`; projeto `.gemini/settings.json` (tambem existem os niveis system e admin). Skills: `~/.gemini/skills`, `~/.agents/skills`, `.gemini/skills`, `.agents/skills` e skills de extensoes.
- Desligar: `{"skills": {"disabled": ["minha-skill"]}}`. Nome sem diferenca de maiusculas; arrays de todos os escopos sao somados (UNION). Vale apos reiniciar ou `/skills reload`. Nao aceita caminho.
- CLI: `/skills disable <nome> [--scope workspace]` (padrao `user`). Religar: `/skills enable <nome>`, que remove o nome das listas gravaveis, ou editar o array.
- Tudo off: `{"skills": {"enabled": false}}`; admin: `admin.skills.enabled=false`.
- Extensao: `gemini extensions disable <nome> [--scope]`; skills de extensao inativa nao carregam.
- Desde: PR #15952 (commit a26463b, 2026-01-07).
- Fontes: `packages/cli/src/config/settingsSchema.ts` (bloco `skills`, ~L2516), `packages/cli/src/utils/skillSettings.ts`, `packages/core/src/skills/skillManager.ts` L153/L181-184, `docs/cli/skills.md` L75-95 - https://github.com/google-gemini/gemini-cli

### Qwen Code - src+docs
- Arquivos: `~/.qwen/settings.json`, `.qwen/settings.json`. Skills: `~/.qwen/skills`, `.qwen/skills`, extensoes e embutidas.
- Desligar: `{"skills": {"disabled": ["pdf"]}}`. Nome sem diferenca de maiusculas, somado entre escopos, aplica sem reiniciar. Skills de extensao se chamam `<ext>:<nome>`, e as duas grafias funcionam. UI: `/skills` (painel com toggle).
- Religar: tirar da lista. Existem tambem `skills.defaultDisabled` e `skills.enabled` (array, so anula `defaultDisabled`, nunca `disabled`).
- Tudo off: nao ha booleano. O mais proximo e `{"skills": {"disabledLevels": ["project","user","extension","bundled"]}}` (pede reinicio).
- Fontes: `packages/cli/src/config/settingsSchema.ts` ~L2570-2660, `docs/users/features/skills.md` - https://github.com/QwenLM/qwen-code

### opencode - src+docs
- Arquivos: `~/.config/opencode/opencode.json[c]`, `opencode.json[c]` no projeto. Os dois nomes sao lidos e mesclados por chave (`.jsonc` por ultimo; `packages/core/src/config/discovery.ts`, `names`). Com os dois presentes, o app le ambos e recusa editar. Le tambem `.claude/skills`, `~/.claude/skills`, `.agents/skills` e `~/.agents/skills`.
- Desligar: `{"permission": {"skill": {"*": "allow", "minha-skill": "deny", "interno-*": "deny"}}}`. Com `deny` a skill some da lista do modelo (`Permission.evaluate("skill", id) !== "deny"`); com `ask`, o modelo pede confirmacao. Por agente: `agent.<nome>.permission.skill`.
- Religar: remover a entrada ou por `"allow"`.
- Tudo off: `"skill": {"*": "deny"}`, ou `tools: {skill: false}` por agente. Env: `OPENCODE_DISABLE_CLAUDE_CODE_SKILLS` (ignora `.claude/skills`).
- Fontes: `packages/core/src/skill.ts` L33-34, `packages/web/src/content/docs/skills.mdx` - https://github.com/anomalyco/opencode (antigo sst/opencode)

### Kilo Code - src
- Base opencode. Arquivos: `kilo.jsonc`/`kilo.json`/`opencode.json[c]`; global `~/.config/kilo/` (deduzido de `Global.Path.config`), projeto `.kilo/kilo.jsonc`. Skills: `~/.kilo/skills`, `.kilo/skills`, `~/.agents/skills`, `.agents/skills`.
- Desligar, religar e tudo off: igual ao opencode (`permission.skill` com `deny`/`allow`, `tools.skill=false`).
- Fonte: `packages/opencode/src/skill/index.ts` - https://github.com/Kilo-Org/kilocode ; https://kilo.ai/docs/customize/skills

### Factory droid - docs (codigo fechado)
- Arquivos: `~/.factory/settings.json`, `<proj>/.factory/settings.json`.
- Desligar: `{"disabledSkills": ["deploy-production"]}`. As listas de usuario e projeto sao somadas, e o desligamento vence. Alternativas: `/skills` + Espaco, ou frontmatter `enabled: false`.
- Religar: tirar da lista (desde que nenhum outro nivel ou o frontmatter desligue).
- Tudo off: nao documentado. Plugin: `"enabledPlugins": {"plugin@marketplace": false}` ou `/plugins`.
- Fontes: https://docs.factory.com/cli/configuration/skills , https://docs.factory.com/cli/configuration/plugins

### GitHub Copilot CLI - docs
- Arquivos: `~/.copilot/settings.json`. Desde 1.0.93 (2026-10-07), chaves de usuario deixadas em `config.json` sao ignoradas. Repo: `.github/copilot/settings.json` e `settings.local.json` (o local sobrepoe; `disabledSkills` e uniao dos niveis). Com os dois presentes, o app le ambos e recusa editar (religar exigiria mexer nos dois). `ignoredSkillsLocations` nao e chave de repo (ignorada la).
- Desligar por nome: `{"disabledSkills": ["minha-skill"]}`. Por pasta: `{"ignoredSkillsLocations": ["/abs/dir"]}` (pasta e descendentes; aceita `~`). O app so le essa chave: a skill dentro da pasta aparece desligada no Copilot, e religar pelo app nao e oferecido. O repo pode acrescentar nomes, mas nao tirar os do usuario.
- CLI: `copilot skill disable|enable NOME`, `/skills`.
- Tudo off: nao ha.
- Plugin: `{"enabledPlugins": {"nome@mkt": false}}` ou `copilot plugin disable`.
- Versoes: chave renomeada para `disabledSkills` em 1.0.15 (2026-04-01); `skill enable/disable` em 1.0.85 (2026-09-16).
- Fontes: https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference , https://github.com/github/copilot-cli/blob/main/changelog.md

### VS Code (Copilot Chat) - src
- Desligar uma skill: so pela UI (`/skills` ou Agent Customizations > Skills). A lista de URIs vai para a chave `chat.disabledPromptFiles.skill` no armazenamento interno do VS Code (SQLite de estado, escopo PROFILE), **nao** para o settings.json. O app nao deve editar esse banco.
- Alternativas em arquivo:
  - frontmatter `disable-model-invocation: true` + `user-invocable: false`;
  - `"chat.agentSkillsLocations": {"dir": false}` (por pasta, obsoleto).
- Tudo off: `"chat.useAgentSkills": false`.
- Skills de extensao (contribuicao `chatSkills`) ou de plugin (`/plugin:nome`) somem ao desativar a extensao ou o plugin.
- Fontes: microsoft/vscode `src/vs/workbench/contrib/chat/common/promptSyntax/service/promptsServiceImpl.ts` (~L570, L1004-1030); https://code.visualstudio.com/docs/agent-customization/agent-skills

### Cline - src
- Skills: `~/.cline/skills`, `.cline/skills`, `.clinerules/skills`, `.claude/skills`.
- Desligar: toggle na aba Skills. O estado fica em dois lugares:
  - no estado da extensao (`globalSkillsToggles`/`localSkillsToggles`, chave = caminho do SKILL.md);
  - **reescrevendo o SKILL.md** com `disabled: true` no frontmatter (`setSkillDisabledInFrontmatter`). E esse campo que vale para o modelo.
- Religar: o toggle tira `disabled` (e um `enabled: false` antigo). A mao: apagar `disabled: true`.
- Risco: num symlink para `~/.agents/skills`, o campo e gravado no deposito canonico.
- Skills desde v3.48.0 (2026-01-10).
- Fontes: cline/cline `apps/vscode/src/core/controller/file/toggleSkill.ts`, `apps/vscode/src/core/context/instructions/user-instructions/skills.ts` (~L12-73), `apps/vscode/src/shared/storage/state-keys.ts`

### Crush - src
- Arquivos: `~/.config/crush/crush.json`; projeto `crush.json`/`.crush.json` (mais `crushrc`/`.crushrc`, em shell). Todos sao mesclados; na mesma pasta `.crush.json` vence (`internal/config/load.go`, `lookupConfigs`). Com os dois JSON presentes, o app le ambos e recusa editar.
- Desligar: `{"options": {"disabled_skills": ["crush-config"]}}` ("List of skill names to disable and hide from the agent"). Religar: tirar da lista.
- Tudo off: nao ha (`disabled_tools` vale para ferramentas).
- Fontes: `internal/config/config.go` L480, `internal/agent/prompt/prompt.go` (`skills.Filter`), `schema.json` - https://github.com/charmbracelet/crush

### Hermes agent - src
- Arquivo: `~/.hermes/config.yaml` (perfis em `~/.hermes/profiles/<p>/`).
- Desligar: `skills: {disabled: [skill-a], platform_disabled: {telegram: [skill-c]}}`. Usa o nome do frontmatter. Skills essenciais (`hermes-agent`) nao desligam.
- Religar: tirar da lista, ou usar o menu `hermes skills`.
- Tudo off: nao ha. `hermes skills opt-out` so impede a copia das skills embutidas. Plugin: `plugins.disabled`.
- Fonte: `hermes_cli/skills_config.py` (`get_disabled_skills`/`save_disabled_skills`) - https://github.com/NousResearch/hermes-agent

### pi (badlogic/pi-mono) - src+docs
- Arquivos: `~/.pi/agent/settings.json` (caminhos relativos ao diretorio do agente); `<proj>/.pi/settings.json` (relativos a `.pi`).
- Desligar por caminho: `{"skills": ["-~/.agents/skills/foo"]}`. `-caminho` exclui exatamente (SKILL.md ou a pasta dele); `!glob` exclui por padrao. Vale para skills autodescobertas. `pi config` e a tela interativa que grava essas entradas.
- Religar: apagar a entrada ou usar `+caminho` (`-` vence `+`).
- Pacote: `"packages": [{"source": "...", "skills": []}]`.
- `enableSkillCommands: false` so esconde os comandos `/skill:`.
- Fonte: `packages/coding-agent/src/core/package-manager.ts` (~L700-744, L2419-2480), `packages/coding-agent/docs/settings.md`

### oh-my-pi (omp) - docs + src do loader
- Arquivos: `~/.omp/agent/config.yml`; o legado `~/.omp/agent/settings.json` e migrado e vira `.bak`. Projeto: `.omp/config.yml`. Arrays SUBSTITUEM entre camadas.
- Desligar:
  - `skills: {ignoredSkills: ["foo", "time/*"]}`;
  - allowlist `includeSkills`;
  - `disabledExtensions: ["skill:foo"]`;
  - frontmatter `enabled: false`.
- Tudo off: `skills.enabled: false`. Ha tambem toggles por fonte (`enableClaudeUser`, `enableAgentsUser`...) e `disabledProviders`.
- Fontes: https://github.com/can1357/oh-my-pi/blob/main/docs/skills.md (L106-135), `packages/coding-agent/src/extensibility/skills.ts` L275-356

### OpenClaw - docs
- Arquivo: `~/.openclaw/openclaw.json` (JSON5).
- Desligar: `{skills: {entries: {"minha-skill": {enabled: false}}}}`. A chave e o `name`, ou `metadata.openclaw.skillKey` se a skill definir um. Vale tambem para skills embutidas.
- Religar: `enabled: true` ou apagar a entrada.
- Allowlists: `skills.allowBundled`, `agents.defaults.skills`, `agents.entries.<id>.skills: []`. Plugin: `plugins.entries.<id>.enabled: false`.
- Fonte: https://github.com/openclaw/openclaw/blob/main/docs/tools/skills-config.md L11-44, L284-352

### Mistral Vibe - src
- Arquivos: `./.vibe/config.toml`, `~/.vibe/config.toml` (ou `$VIBE_HOME`). Listas concatenadas entre camadas.
- Desligar: `disabled_skills = ["minha-skill", "exp-*", "re:^tmp"]`. Na TUI, `t` no navegador de skills grava a mesma chave.
- Religar: tirar da lista.
- Allowlist: `enabled_skills = [...]`, que vence `disabled_skills`.
- Desde a serie 2.x (presente em v2.26.1, 2026-10-09; ausente em v1.3.0).
- Fonte: `vibe/core/config/vibe_schema.py` L537-551, `vibe/core/skills/manager.py` L152-164 - https://github.com/mistralai/mistral-vibe

### Tabnine CLI - docs
- Desligar: `{"skills": {"disabled": ["minha-skill"]}}` em settings.json (usuario e workspace, somados), ou `tabnine skills disable <nome> [--scope user]` / `enable`. O caminho exato do settings.json nao e documentado.
- Fonte: https://docs.tabnine.com/main/getting-started/tabnine-cli/features/agent-skills

### Junie (JetBrains) - docs
- Arquivos: `~/.junie/config.json`, `<root>/.junie/config.json`. Nao ha chave de skill.
- Desligar: `/skills` (Enter/Espaco) ou `/skills <nome> disable`. E persistente, mas a doc nao diz em qual arquivo. Religar: `/skills <nome> enable`.
- `"skill-default-locations": false` desliga as pastas de usuario e projeto (nao as de extensoes nem as embutidas).
- Fontes: https://junie.jetbrains.com/docs/agent-skills.html , https://junie.jetbrains.com/docs/junie-cli-configuration.html

### OpenHands - src
- Desligar: pela UI de Settings. Grava `disabled_skills` (deny-list) e `enabled_skills` (allowlist das embutidas) em `app_preferences` no servidor (canonico desde agent-server 1.27). Nao ha arquivo editavel a mao.
- Fonte: https://github.com/OpenHands/OpenHands/blob/main/src/utils/skill-enablement.ts

### Augment - docs
- IDE (VS Code 0.789.0+, beta): cada skill tem modo Auto / Manual / **Disabled**. Onde isso e guardado nao esta documentado.
- Auggie CLI: nenhuma chave de skill. Plugin: `"enabledPlugins": {"p@mkt": false}` em `~/.augment/settings.json`.
- Fontes: https://docs.augmentcode.com/using-augment/skills , https://docs.augmentcode.com/cli/plugins.md

### Zed - src
- Le apenas `~/.agents/skills` e `<worktree>/.agents/skills`.
- Nao ha liga/desliga. O mais proximo:
  - (a) frontmatter `disable-model-invocation: true`;
  - (b) `{"agent": {"tool_permissions": {"tools": {"skill": {"always_deny": [{"pattern": "/minha-skill/SKILL\\.md$"}]}}}}}`, que bloqueia so a invocacao pelo modelo (o `/comando` ainda funciona).
- Tudo off: `"skill": {"default": "deny"}`.
- Fontes: zed-industries/zed `docs/src/ai/skills.md`, `docs/src/ai/tool-permissions.md`, `crates/agent_skills/README.md`

### Kiro - docs
- Sem chave de skill. Restringir so por allowlist num agente custom: `{"resources": ["skill://.kiro/skills/quero/SKILL.md"]}` + `kiro-cli settings chat.disableInheritingDefaultResources true` + `chat.defaultAgent <agente>`.
- A propria doc se contradiz sobre a heranca por agentes custom.
- Fontes: https://kiro.dev/docs/skills/ , https://kiro.dev/docs/custom-agents/configuration-reference/

---

## Sem interruptor por skill (com evidencia)

| Ferramenta | Evidencia | Mecanismo mais proximo |
|---|---|---|
| Devin CLI | docs de config/permissions sem chave de skill nem matcher `Skill(...)` (docs.devin.ai/cli/reference/configuration, /permissions) | frontmatter `triggers: [user]` (so manual); `read_config_from: {claude: false, ...}` desliga fontes inteiras; tirar o link |
| Windsurf / Devin Desktop | docs.devin.ai/desktop/cascade/skills: so `name`/`description`, sem toggle | toggle de leitura de config do Claude Code; tirar o link |
| Cursor (IDE e cursor-agent) | cursor.com/docs/context/skills e cli/reference/configuration: `cli-config.json` sem chave de skills | `disable-model-invocation: true` (so manual); IDE: toggle "Include third-party Plugins, Skills..." (so some com `.claude`/`.codex`); tirar o link |
| Roo Code | `src/services/skills/SkillsManager.ts` filtra so por modo (repo arquivado em 2026-05) | frontmatter `modeSlugs: [...]` |
| Kimi CLI | `src/kimi_cli/skill/__init__.py` `discover_skills()` sem filtro; `config.py` so tem `merge_all_available_skills` e `extra_skill_dirs` | `--skills-dir` (allowlist de pastas); tirar o link |
| Goose | `crates/goose/src/skills/client.rs` sem deny-list; busca por `disabled_skills` vazia | desligar a extensao `skills` (tudo); `plugins: {"<raiz>": {enabled: false}}` |
| Continue | `core/config/markdown/loadMarkdownSkills.ts` lista todo SKILL.md | desligar a ferramenta `read_skill` (tudo); tirar o link |
| Amp | ampcode.com/docs/customize/skills e cli/settings | `amp.skills.disableClaudeCodeSkills` / `disableGlobalAgentsSkills` (fontes inteiras) |
| Warp | `app/src/ai/skills/skill_manager.rs` ~L370: "Path-based user skills are always controlled by normal path scoping" | tirar o link |
| Rovo Dev | support.atlassian.com/rovo/docs/extend-rovo-dev-cli-with-agent-skills | `/skills` so apaga |
| Grok Build | docs.x.ai/build/features/skills-plugins-marketplaces | frontmatter `user-invocable: false` |
| Trae | doc nao legivel (JS); nada encontrado | verificar no app |

Ainda nao pesquisadas (resto do catalogo): aider-desk, antigravity, astrbot, bob, codebuddy, cortex, deepagents, dexto, firebender, forgecode, iflow-cli, kode, lingma, qoder, replit, trae-cn, zencoder e outras de baixa prioridade.
