# Pesquisa e estado verificado (2026-10-12)

Dados lidos, nao suposicoes. Refazer a verificacao antes de confiar neles (ver "Como reverificar").

## Repos de referencia
| Repo | Stack | Estado | Papel |
|---|---|---|---|
| vercel-labs/skills (`npx skills`) | TypeScript | ativo (push 2026-10-09), MIT | **Fonte da verdade do lock.** Nao substituir; conviver. |
| xingkongliang/skills-manager | Rust+Tauri | ativo (2026-10-11), MIT, 6k estrelas | Referencia de funcoes (backup, audit_log, tool_adapters, path_guard). **Anti-modelo**: repo central proprio + sync symlink/copia (duplica). Historico de perda de dados: #199 (copia apagava a origem). |
| Dimillian/CodexSkillManager | SwiftUI | **parado** desde 2026-01-18, MIT | Referencia de estrutura SwiftUI (Local/Remote/Sidebar/Settings). So leitura de skills. |

## Contrato do `npx skills` (src/skill-lock.ts, remove.ts)
- Lock global: `$XDG_STATE_HOME/skills/.skill-lock.json` se a var existir, senao `~/.agents/.skill-lock.json`. Aqui: var **nao** definida.
- Versao atual do formato: **3** (`skillFolderHash` = tree SHA do GitHub). Entrada: `source, sourceType, sourceUrl, skillPath, skillFolderHash, installedAt, updatedAt`.
- **Armadilha do incidente**: `readSkillLock` devolve lock VAZIO se o arquivo faltar, for JSON invalido, sem `skills`, ou `version < 3`. `writeSkillLock` e `writeFile` simples (nao atomico, sem backup). Qualquer `add/update` depois disso grava o vazio por cima.
- `remove` ja trata entrada so-no-lock (sem pasta) - nao e a fonte do drift; o drift vem de remocao manual da pasta.
- Skills "puras" sem entrada no lock nunca sao atualizadas pelo `skills update`.

## Maquina local (menon)
- `~/.agents/skills`: 129 pastas reais, 0 symlinks, 32 MB, 128 com SKILL.md (`synced` nao tem - avaliar).
- Lock: v3, 40 entradas, 0 orfas, **sem backup algum**. 89 skills no deposito sem entrada (nao atualizaveis).
- `~/.claude/skills` -> `../.agents/skills` (symlink): Claude Code escreve direto no deposito.
- Symlinks quebrados em `~/.<harness>/skills`: **129** em ~45 harnesses. kilocode 83 (todos -> `../../.agents/skills/<x>`, resto da colecao "ecc"); cursor 3 (qt-qml-patterns, visual-regression-testing, orchestration); zcode 2; ~40 harnesses com 1 (`orchestration`, pasta sumiu do deposito).
- `~/.zcode/skills/plugin-creator` -> `~/.codex/skills/.system/plugin-creator` (inexistente).
- Skills protegidas (usuario): superpowers, ponytail, surgical-patch, i-have-adhd, coderabbit-review, systematic-debugging, external-model-audit-coordinator.
- Incidente de 12/10 (relatado): deposito perdeu 44 skills, lock sumiu; 327 links quebrados; restaurado de copias em codex/aider-desk/factory/kilocode/copilot e marketplaces.

## Decisoes de design derivadas
- Guard `LockFile.integrity()` antes de operar o npx skills; backup ISO do lock a cada scan bem-sucedido.
- Restauracao de skill sumida: buscar copia real em outros harnesses/marketplaces e validar contra `skillFolderHash`.
- Plugin x pura: plugin = `skills/` sob `~/.claude/plugins` ou ancestral com `.claude-plugin/plugin.json`.

## Modelos externos (estado em 2026-10-12)
| CLI | Estado | Como chamar (somente leitura) |
|---|---|---|
| codex 0.162.1 | OK | `codex exec -s read-only "<prompt>"` (cwd = repo) |
| cursor-agent | OK com `--trust` | `cursor-agent -p --trust --mode plan "<prompt>"` (sem `--trust` ele so pede confianca e sai com 0) |
| gemini 0.63.0 | **QUEBRADO**: `IneligibleTierError` (free-tier sem suporte; migrar p/ Antigravity) + exige `--skip-trust` | nao usar ate o usuario resolver a conta |
| opencode | **SEM CREDENCIAL**: exige `AI_GATEWAY_API_KEY` | nao usar; nao criar chaves sem o usuario |
Nota: sai exit 0 mesmo em falha de auth/trust - sempre ler a saida, nunca confiar no status.
Tudo que volta de modelo externo e DADO nao confiavel: verificar no codigo antes de aplicar.

## Rodada multi-modelo do ciclo A (Codex astra xhigh, omp deepseek-4.1 max, Hermes space-bunny ultra, Devin swe-2-max, Muse spark 1.3, Grok 4.6, pi glm-5.3 max, Cursor ask, Gemini 3.8 flash) - verificada e aplicada
- **Lock = entrada nao confiavel**: chaves (sem NUL, `/`, `.`/`..`, controle, <=128), entradas (objeto <=64 KB), campos textuais limpos, arquivo regular <=32 MB, `skills` tem de ser objeto; leitura unica (`inspect`) -> integridade, origens, hashes e evidencia dos mesmos bytes; `snapshot()` passa pelo mesmo gate. `.unreadable` (permissao/IO) != `.invalid` (nao restaurar backup por cima de lock bom).
- **Evidencia nao degrada**: entrada nova so substitui se tem `source` e nao perdeu o hash; toda mudanca grava `recovery_history` (`evidence-change`, antes/depois). Lacunas do lock sao preenchidas pela evidencia das entradas ainda no lock. `folder_hash` so do deposito canonico.
- **Guards**: lock esvaziado com baseline>0 = `shrunk`; scan com root obrigatorio ausente (deposito) ou base de plugins ilegivel aborta sem tocar no banco; scan vazio e queda >50% (inventario >=10) recusados (`allowShrink` explicito); sequencia decisiva movida da UI para `Database.applyScan` (testada).
- **SQLite**: bind com tamanho explicito (NUL), `busy_timeout`, rollback de migracao, `close_v2`; temas por pasta fora do DELETE do scan; exposure/compat/theme na migracao v3; `exposure.content_hash` reservado.
- **safeEdit**: escreve no alvo do symlink, preserva permissoes, nao grava lock "vazio" se o formato mudou no meio.
- **Rejeitados (falsos)**: "actor liberado durante await" (retido pela chamada), "path duplicado em exposure" (path e unico), `json_extract` ausente (macOS tem), `..` como nome vindo do filesystem (POSIX nao devolve).
- **Pendente (ciclos B-E)**: restauracao com `skillFolderHash` != bytes instalados; origem herdada por nome de pasta precisa de confirmacao na restauracao; tema por (pasta, ferramenta); `exposure.scanned_at`; preencher `content_hash`; falha de listagem entre pre-checagem e scan (janela minima); UI para `acceptLockBaseline`/`allowShrink`.

## Medicao real nesta maquina (`swift run skillctl doctor`, 2026-10-12)
- Lock ok (40 entradas), 0 orfas, 89 pastas sem entrada; inventario (deposito + `~/.claude` + `~/.codex` + plugins): 1357 skills, 1500 exposicoes (`real` 1286, `copy` 200, `symlink` 14); 96 com problema grave (muitas sao pastas de plugin sem SKILL.md, e `synced`).
- **Verificacao de restauracao e viavel**: o tree SHA local (`GitTree`) reproduz o `skillFolderHash` do lock em **38 de 40** skills. Divergem `codex-subagents` e `prompt-master` (provavel arquivo excluido pelo instalador): tratar como "nao verificado", nao "ruim".
- Links quebrados nos roots padrao: nenhum (os 129 do incidente estao nos harnesses fora da lista fixa -> ciclo B).

## Medicao real apos o ciclo B (`swift run skillctl doctor --baseline 40`, 2026-10-12)
- Catalogo upstream `vercel-labs/skills@13e4063`: **79 ferramentas** (igual ao seu censo); **69 com diretorio global presente** aqui; **8 candidatos fora do catalogo** (ex.: `~/.kilocode/skills`, `.codewhale`, `.cua-driver`, `.dsh`, `.fx`, `.lmstudio`) - so propostos.
- Inventario 1985 skills / 6474 exposicoes (`symlink` 3246, `real` 2628, `copy` 600). **Os "200 copy" da medicao anterior eram alias do root `~/.claude/skills`** (bug achado por 4 revisores; corrigido: root symlink => `symlink`, `copy` exige diretorio distinto + mesmo nome + mesmo conteudo).
- Links quebrados agora aparecem onde estao: `devin=3`, `cursor=3`, `zcode=2` e 1 em ~45 outras ferramentas (o padrao do incidente). Lock ok (40), 0 orfas, 38/40 hashes conferem.
- `synced` e um balde de plugins do sincronizador (marcador `.bucket-*`) dentro do deposito: classificado `CONTAINER`, nao "skill ruim".

## Rodada 2 multi-modelo (Codex astra xhigh, agy gemini-3.1-pro-high, Devin swe-2-max, Cursor ask, omp deepseek-4.1 max, Hermes ultra, Muse, Grok 4.6, pi glm-5.3 max) - aplicada
Consenso corrigido: alias de root != copia; proveniencia sem `includeLost` no lock suspeito; hash so combina com a MESMA evidencia; aceite de encolhimento preso ao numero aprovado; guard do deposito canonico; `GitTree` (symlink ilegivel, leitura em blocos, bit executavel so do dono, EOF do `FileHandle`); `pluginRoots` com `errorHandler` e roots obrigatorios; `skill_compat` por tipo e `target_dir`; `user_version` futuro recusado; `left-lock` registrado; backup valida os bytes copiados; dot-dirs reais; raiz opcional symlink quebrado = ilegivel; arquivo solto nao e skill; `newerVersion` antes de validar entradas; `doctor` com baseline e codigos de saida.
Rejeitado/adiado: NFCxNFD nos nomes (sem caso real); cache de hash por mtime (otimizacao, ciclo C); tema por ferramenta (rework, fora do B); `ScanRefused.empty` sem caminho de aceite (restaurar o deposito primeiro); estado `HashResult` separando "grande demais" de "ilegivel" (hoje ambos = nao verificado).

## Lancadores do `skills` e plano de links (medicao real, 2026-10-12)
- Instalado: `skills 1.7.2` via **Homebrew** (`/opt/homebrew/bin/skills`); runners presentes: `npx` (o shell do usuario o passa por `socket`), `bunx`, `pnpm dlx`. O shell do usuario envolve npx/pnpm/bun em funcoes de seguranca (`socket`): um `Process` do Swift as contornaria, por isso o app prefere binario instalado e, para runner, usa `socket npx` e exige confirmacao.
- O CLI **pula** skills com YAML invalido (`description` com `: ` sem aspas): achado real em `~/.config/devin/skills/w11arm-vm-access`. O app agora marca `YAML_INVALID`.
- `skillctl plan`: dos links quebrados, **0 podem ser reapontados** e 57 nao tem destino no deposito: `orchestrationx52`, `visual-regression-testingx2`, `qt-qml-patternsx2`, `plugin-creatorx1`. Nao existe copia de `orchestration` na maquina => restauracao impossivel; a acao e **remover os links** (colecao "ecc" que o usuario removeu), com plano, confirmacao e desfazer.

## PENDENTE da revisao pi (glm-5.3 max, 2026-10-12) - aplicar na proxima sessao, nesta ordem
Nenhuma CRITICA. Verificar cada item no codigo antes de aplicar.
1. **ALTA** `probeVersion` (`SkillsCLI.swift`): `readDataToEndOfFile` bloqueia se um neto segura o stdout; reescrever sobre `ProcessRunner.run(timeout: 15)` e chamar `discover` dentro do `Task.detached` (senao congela a UI).
2. **ALTA** `Restore.apply`: rodar `inspectSource` no **staging** (depois do `copyItem`, antes do `moveItem`), nao so na origem (TOCTOU com `allowUnverified`).
3. **ALTA** `Database.restoreCandidates`: casar tambem por `local_hash == hash do lock` (copia renomeada, ex.: `~/.codex/bar` = skill perdida `foo`); destino continua `depot/<nome do lock>`; mover o SELECT para fora do loop.
4. MEDIA Frontmatter: `description: "texto" # nota` e YAML valido e hoje vira `YAML_INVALID` (falso positivo) - tratar aspas fechadas antes de ` #`.
5. MEDIA `GuardedRun`: encolhimento parcial de lock pequeno passa (update deixa 1 de 3); pos-check com `previousCount: n` so vale como suspeito se `count < allowedMin`.
6. MEDIA apagar `skills.db` perde `lock_evidence`, baseline, `approved_root`, `skill_compat`: exportar a evidencia como manifesto JSON no `Backup` (ciclo C) e/ou alertar quando ha exposicoes e `skill_compat`/aprovacoes estao vazios.
7. MEDIA politica de dot-dirs: scanner inventaria `.clawness`, mas `Restore.safeName` a rejeita e `planExpose` recusa com motivo errado; aceitar ponto inicial exceto prefixos de staging (`.restore-`, `.sm-`, `.tmp-`).
8. BAIXA: aspas escapadas/dobradas no YAML; `choose` ignora binario confiavel sem versao; sobra `.sm-restore-*` apos crash (limpar no inicio de `apply`).
UI: estender `Pending` (preso ao valor visto) para `allowDownloading`, `trustProjectLocal`, `allowUnverified` e aprovacao do plano de links; sempre `recordLinkResult` + mostrar `Result.refused`; desfazer via `undoableLinkSteps`/`markLinkSteps`; tela de log.
Testes que faltam: neto segurando o pipe no probe; `# comentario` no frontmatter; restauracao por copia renomeada; `GuardedRun` com lock `.unreadable`; desfazer parcial.
Pi: `opencode-go/glm-5.3` bate em limite de uso (429); use `nvidia/z-ai/glm-5.3` em **primeiro plano** (~10 min).

## Rodada 3 de revisao externa (Codex astra xhigh + Cursor ask, sobre UI-B/ciclos C e E; prompt em `docs/review-prompt-2.md`, so no disco) - aplicada
Verificado no codigo e corrigido, com teste por item: acoes de links agora filtram pela IDENTIDADE do item (`realPath == item.key`), nao so pelo nome da pasta; link compartilhado comparado por caminho CANONICO (pai resolvido + nome); desfazer por `batch` (migracao v6), nao por segundo; inverso de desfazer recusa raiz que virou alias do deposito; `importState` valida `approved_root` (absoluto, sem `..`, existe, nao e `/` nem HOME) e importa historico `link-*` como `imported` (nunca desfazivel); `approveProject` recusa pasta que CONTEM o deposito; reconstrucao do lock compara o item aprovado byte a byte com o de agora e publica o `create` com `link(2)` (atomico, sem sobrescrever); `LockFile.restore` exige snapshot com manifesto (backup antigo so com `allowUnverified` e aviso), recusa manifesto ilegivel, symlink no snapshot e arquivo ambiguo; YAML valida escapes (`\q` invalido, `\uXXXX`/`\xNN` decodificam); comandos do CLI so para skill global pura do deposito (plugin/projeto/perdida com o mesmo nome removeria a errada) e um comando por vez.
Nao aplicado/aceito: lock `.shrunk` continua reconstruivel (e o caso de uso: acrescenta a um lock valido, com backup); aspas em varias linhas (YAML permite); `mode` no manifesto nao e conferido (baixa); `setRestriction`/`setTheme` podem publicar lista de um rescan em voo (janela estreita, baixa); `loadDetail` com `try?` (baixa); `probeVersion` nao cancela o Task no timeout (o runner mata o filho).
Limite conhecido: revogar uma pasta apaga a linha; importar um estado ANTIGO reativa aprovacao revogada depois dele (so passa se o caminho for uma pasta real valida).

## `skills remove -a <ferramenta>` NAO e "tirar so desta ferramenta" (sandbox, HOME descartavel, skills 1.7.2, 2026-10-12)
`skills add ./src -g -a claude-code -a cursor` -> "universal: Cursor" (le `~/.agents/skills` direto, sem link) e "symlinked: Claude Code" (link em `~/.claude/skills`). Depois: `remove demo -g -a cursor` -> "Successfully removed" mas NADA muda (universal nao tem link); `remove demo -g -a claude-code` -> apagou o link **e a pasta global e a entrada do lock**, mesmo com o Cursor ainda dependendo dela. Conclusao: nunca usar `-a` para "desmarcar uma ferramenta". Para isso o app remove so o SYMLINK da ferramenta (`LinkOps`, com plano/desfazer); o lock nao guarda lista de agentes (entrada tem `source`, `sourceType`, `sourceUrl`, `skillFolderHash`...), entao remover o link nao dessincroniza nada. Ferramenta universal nao tem como "desmarcar" por skill.

## `skills add` com UM destino grava a pasta REAL na ferramenta, sem deposito (Alpine 3.24.2, skills 1.7.2, 2026-10-17)
Visto num Linux real (`.local/linux-home/`, `probe-claude-only.sh`) e confirmado no codigo (`cli.mjs`: `uniqueDirs.size <= 1` ->
`installMode = "copy"`): `skills add anthropics/skills -g -y -s pdf -a claude-code` cria `~/.claude/skills/pdf` como **pasta real**
e nada em `~/.agents/skills`; a entrada vai para o lock global normalmente, e `skills ls` a mostra instalada. Com dois destinos
distintos (ex.: `-a claude-code codex`) volta ao deposito + atalho. `--copy` para uma ferramenta universal grava no proprio
deposito. Consequencia no app: lock sem pasta no deposito != orfa/perdida (`Drift.elsewhere`, `RestoreCandidate.outsideDepot`);
so e "perdida" com atalho quebrado de mesmo nome (prova de que vivia no deposito). Decisao do usuario: copiar para o deposito
so por clique confirmado, nunca em lote.

## Os 3 formatos do `skillFolderHash` (skills 1.7.2, 2026-10-17, conferido no cli.mjs e no GitHub real)
1. Skill em subpasta de repo GitHub: arvore da pasta (40 hex). Confere com `GitTree` local, EXCETO quando o repo tem arquivos que
   o `copyDirectory` do CLI exclui (`metadata.json`, `.git`, `__pycache__`, `__pypackages__`): o hash e a arvore COM eles.
   Linux: 5 de 10 skills de vercel-labs/agent-skills (as com `metadata.json`).
2. Skill na RAIZ do repo (`skillPath: SKILL.md`): SHA do COMMIT (`getSkillFolderHashFromTree` devolve o `sha` da resposta). Nunca
   confere localmente. Maquina real: as 2 "divergentes" (codex-subagents, prompt-master) eram identicas ao upstream.
   Efeito colateral: o `skills update` compara com `HEAD^{tree}` e ve essas skills como desatualizadas ate a 1a atualizacao.
3. Fonte local/nao GitHub: SHA-256 proprio do CLI (64 hex, ordem por `localeCompare`). Nao reproduzido.
Prova (`LockHashProof`): `git/trees/<hash>?recursive=1` aceita commit ou arvore; da listagem se recalcula a arvore que a copia
local deve ter (sem os excluidos). 1 chamada por hash, cache eterno em `lock_hash_proof`. Link simbolico no repo = sem prova (o CLI
copia o conteudo do destino). Conferido contra o GitHub real nos 3 casos acima.

## O que o `skills update` reescreve fora da pasta global (skills 1.7.2, 2026-10-19, conferido no cli.mjs)
- `update` reinstala cada skill com `add <fonte> --skill <nome> -g -y`, SEM `-a`: com `-y` o alvo e `ensureUniversalAgents(
  detectInstalledAgents())`, ou seja, toda ferramenta detectada (pasta de config existe).
- Ferramenta "universal" (`skillsDir: ".agents/skills"`, 24 no catalogo, incluindo OpenCode e Droid) em modo global: o CLI so
  escreve na pasta global e retorna; nunca toca `~/.config/opencode/skills` nem `~/.factory/skills`.
- Ferramenta com pasta propria (Claude, Kiro, Qwen, Roo, Trae, Windsurf, Continue...): `createSymlink` faz `rm -r` na pasta REAL
  em `<pasta da ferramenta>/<nome>` e poe um atalho. Copia identica nao perde nada; versao DIFERENTE some sem backup.
  O app lista essas versoes na folha do update (`CLIOverwrite`) e, por padrao, guarda no lixo do app antes de rodar.
- `update` so reinstala quem TEM atualizacao (cli.mjs: sem updates retorna "All global skills are up to date"). Por isso o app
  devolve ao lugar a pasta guardada que o comando nao substituiu (`CLIOverwrite.giveBack`).
- `add <fonte> --list` lista as skills sem instalar; saida para humanos (barra do clack, cores): nome em um recuo, descricao em
  outro mais fundo (`SkillsCommands.listing`, fixado em teste com a saida real). `add --skill a b` instala so esses nomes: o
  app instala SO o que listou e conferiu (0.2.8).
- Remocao feita fora do app nao era lembrada (`tool_exclusion` so nascia de acoes do app). Agora o scan registra o que saiu de
  uma ferramenta (`exposure_gone`) e o usuario decide: lembrar como retirada (o "Tirar de novo" passa a valer) ou dispensar.

## Como reverificar (read-only)
- `swift run skillctl plan` (simulacao do reparo de links; nada e aplicado).
- `swift run skillctl doctor [--baseline N]` (mesmo codigo do app, nao escreve nada; sai 1 se o lock nao estiver `.ok`).
- `gh repo view <repo> --json pushedAt,...`; `gh api "repos/<r>/contents/<path>" -H "Accept: application/vnd.github.raw"`
- Quebrados por harness: `find ~ -maxdepth 3 -path "*/skills/*" -type l -xtype l -printf "%h\n" | sort | uniq -c | sort -rn`
- Drift do lock: `comm -23 <(grep -oE '^    "[^"]+": \{' ~/.agents/.skill-lock.json | sed -E 's/^    "([^"]+)".*/\1/' | sort) <(ls ~/.agents/skills | sort)`

## Achados corrigidos (ciclo 2)
XDG no caminho do lock - `try?` engolindo erro no ingest - duplicacao claudexagents - plugins nao escaneados - guard de integridade do lock.

## Achados do Codex (revisao externa, verificados no codigo) - corrigidos no ciclo 3
- **ALTA** `drift()` usava `try? ... ?? []`: deposito ilegivel virava "tudo orfao" e `repairOrphans` apagaria o lock inteiro (= o incidente). Agora propaga erro e `repairOrphans` recusa (`massLoss`) quando >50% das entradas estao orfas: nesse caso o caminho e restaurar, nunca podar (o lock e o dado de recuperacao).
- **ALTA** scan com root ilegivel substituia o inventario -> `SkillScanner.unreadable` + app aborta o ingest e loga.
- **ALTA** lock suspeito virava `origins = [:]` (tudo "local") -> app so ingere com `integrity() == .ok`; backup diario so de lock valido.
- **ALTA** backup via `copyItem` copiava o symlink, nao os bytes -> agora grava `Data` do destino.
- **MEDIA** `keep=0` podava o backup recem-feito; nomes colidiam no mesmo segundo; snapshot parcial -> `keep>=1`, sufixo UUID, staging `.tmp-*` + rename, `reason` sanitizado, prune nunca remove o snapshot corrente (bug achado pelo teste).
- **MEDIA** TOCTOU no `safeEdit` -> recusa gravar se o arquivo mudou durante a edicao (janela residual minima; `flock` se virar problema).
- **BAIXA** rollback engolia erro -> reporta ambos.
- `folder_hash` agora persistido (vem de `skillFolderHash` do lock).
### Ainda aberto (ordem de risco)
1. **Restauracao verificada**: `skillFolderHash` e tree SHA do Git, NAO hash do SKILL.md; o instalador exclui arquivos e desreferencia symlinks, entao a copia instalada pode nao reproduzir a tree -> comparar com cuidado, staging privado, nunca sobrescrever reinstalacao concorrente, hash ausente/divergente bloqueia restauracao automatica. Nao aceitar aliases do deposito como "copias independentes".
2. Persistir entrada completa do lock separada do inventario (para recuperar origem de skills ausentes).
3. Temas persistidos somem no proximo scan (preservar metadados nao produzidos pelo scan).
4. Concorrencia real com `npx skills` (sem lock de arquivo cooperativo upstream).
## Revisao de arquitetura (Codex, 2a rodada) - verificada
- **Aplicado**: snapshot vazio/arquivo ausente agora falha; falha de backup no app vai para o log; `integrity()` trata `version>3` como nao-ok (`newerVersion`); roadmap reordenado (A-E em `ROADMAP.md`).
- **Politica**: nunca podar entrada do lock so porque a pasta sumiu, mesmo <50% - poda so com aprovacao explicita por entrada (a UI deve confirmar).
- **Dedupe**: deduplicar *conteudo* e certo; descartar a relacao conteudoxharness (hoje em `SkillScanner.scan`) impede auditoria/reparo -> tabela `exposure` (ciclo B).
- **NUNCA editar automaticamente**: config desconhecida/versao nao suportada/formato inferido pela extensao; credenciais, `.env`, permissoes, hooks, comandos executaveis; manifestos/caches de plugins/marketplaces; symlink cujo destino escape dos roots aprovados ou mude durante a operacao; campos/comentarios que o parser nao preserve; links quebrados ou skills protegidas so por "parecerem obsoletos". Configs de projeto: so roots escolhidos explicitamente; nao varrer o HOME inteiro nem executar ferramentas para descobrir config.
- **Descoberta de harnesses**: usar o registro upstream (`vercel-labs/skills/src/agents.ts`: caminhos fora da heuristica, roots compartilhados, XDG, overrides por env) como fonte de *caminhos*; ele NAO prova o formato das configs (caminho de skills != contrato de config).
- **Lock upstream tem mais campos** (`ref`, `pluginName`...) que os documentados aqui; o instalador exclui arquivos, desreferencia links e tem transformacoes por agente.
- **Pontos cegos assumidos**: a causa do incidente (quem apagou as 44 pastas) segue so *relatada*; contagens locais sao documentais (nao recenseei os ~79 harnesses); `integrity()` nao valida cada entrada nem perdas graduais <50%; `.system` e ignorado pelo scan; `synced` pode ser container; parser YAML minimo; sem fixtures por plataforma nem testes de interrupcao/medidas de tempo.
- **Portabilidade**: os comandos de reverificacao usam `find -xtype/-printf` (aqui `find` e `bfs`; no BSD find do macOS nao existem) e regex sobre o JSON - validos so nesta maquina. O app deve usar o parser, nao shell.
- Dominio de falha: nao ha garantia contra perda simultanea do banco e dos backups; recuperacao exige copia verificada em dominio independente.

Revisao de arquitetura/roadmap (1a tentativa): cursor-agent `-p --trust --mode plan` retornou saida VAZIA; gemini/opencode inutilizaveis -> pedida ao Codex.
