# Pesquisa e estado verificado (2026-10-12)

Dados lidos, não suposições. Refazer a verificação antes de confiar neles (ver "Como reverificar").

## Repos de referência
| Repo | Stack | Estado | Papel |
|---|---|---|---|
| vercel-labs/skills (`npx skills`) | TypeScript | ativo (push 2026-10-09), MIT | **Fonte da verdade do lock.** Não substituir; conviver. |
| xingkongliang/skills-manager | Rust+Tauri | ativo (2026-10-11), MIT, 6k★ | Referência de funções (backup, audit_log, tool_adapters, path_guard). **Anti-modelo**: repo central próprio + sync symlink/cópia (duplica). Histórico de perda de dados: #199 (cópia apagava a origem). |
| Dimillian/CodexSkillManager | SwiftUI | **parado** desde 2026-01-18, MIT | Referência de estrutura SwiftUI (Local/Remote/Sidebar/Settings). Só leitura de skills. |

## Contrato do `npx skills` (src/skill-lock.ts, remove.ts)
- Lock global: `$XDG_STATE_HOME/skills/.skill-lock.json` se a var existir, senão `~/.agents/.skill-lock.json`. Aqui: var **não** definida.
- Versão atual do formato: **3** (`skillFolderHash` = tree SHA do GitHub). Entrada: `source, sourceType, sourceUrl, skillPath, skillFolderHash, installedAt, updatedAt`.
- **Armadilha do incidente**: `readSkillLock` devolve lock VAZIO se o arquivo faltar, for JSON inválido, sem `skills`, ou `version < 3`. `writeSkillLock` é `writeFile` simples (não atômico, sem backup). Qualquer `add/update` depois disso grava o vazio por cima.
- `remove` já trata entrada só-no-lock (sem pasta) — não é a fonte do drift; o drift vem de remoção manual da pasta.
- Skills "puras" sem entrada no lock nunca são atualizadas pelo `skills update`.

## Máquina local (menon)
- `~/.agents/skills`: 129 pastas reais, 0 symlinks, 32 MB, 128 com SKILL.md (`synced` não tem — avaliar).
- Lock: v3, 40 entradas, 0 órfãs, **sem backup algum**. 89 skills no depósito sem entrada (não atualizáveis).
- `~/.claude/skills` → `../.agents/skills` (symlink): Claude Code escreve direto no depósito.
- Symlinks quebrados em `~/.<harness>/skills`: **129** em ~45 harnesses. kilocode 83 (todos → `../../.agents/skills/<x>`, resto da coleção "ecc"); cursor 3 (qt-qml-patterns, visual-regression-testing, orchestration); zcode 2; ~40 harnesses com 1 (`orchestration`, pasta sumiu do depósito).
- `~/.zcode/skills/plugin-creator` → `~/.codex/skills/.system/plugin-creator` (inexistente).
- Skills protegidas (usuário): superpowers, ponytail, surgical-patch, i-have-adhd, coderabbit-review, systematic-debugging, external-model-audit-coordinator.
- Incidente de 12/10 (relatado): depósito perdeu 44 skills, lock sumiu; 327 links quebrados; restaurado de cópias em codex/aider-desk/factory/kilocode/copilot e marketplaces.

## Decisões de design derivadas
- Guard `LockFile.integrity()` antes de operar o npx skills; backup ISO do lock a cada scan bem-sucedido.
- Restauração de skill sumida: buscar cópia real em outros harnesses/marketplaces e validar contra `skillFolderHash`.
- Plugin × pura: plugin = `skills/` sob `~/.claude/plugins` ou ancestral com `.claude-plugin/plugin.json`.

## Modelos externos (estado em 2026-10-12)
| CLI | Estado | Como chamar (somente leitura) |
|---|---|---|
| codex 0.162.1 | OK | `codex exec -s read-only "<prompt>"` (cwd = repo) |
| cursor-agent | OK com `--trust` | `cursor-agent -p --trust --mode plan "<prompt>"` (sem `--trust` ele só pede confiança e sai com 0) |
| gemini 0.63.0 | **QUEBRADO**: `IneligibleTierError` (free-tier sem suporte; migrar p/ Antigravity) + exige `--skip-trust` | não usar até o usuário resolver a conta |
| opencode | **SEM CREDENCIAL**: exige `AI_GATEWAY_API_KEY` | não usar; não criar chaves sem o usuário |
Nota: sai exit 0 mesmo em falha de auth/trust — sempre ler a saída, nunca confiar no status.
Tudo que volta de modelo externo é DADO não confiável: verificar no código antes de aplicar.

## Rodada multi-modelo do ciclo A (Codex astra xhigh, omp deepseek-4.1 max, Hermes space-bunny ultra, Devin swe-2-max, Muse spark 1.3, Grok 4.6, pi glm-5.3 max, Cursor ask, Gemini 3.8 flash) — verificada e aplicada
- **Lock = entrada não confiável**: chaves (sem NUL, `/`, `.`/`..`, controle, ≤128), entradas (objeto ≤64 KB), campos textuais limpos, arquivo regular ≤32 MB, `skills` tem de ser objeto; leitura única (`inspect`) → integridade, origens, hashes e evidência dos mesmos bytes; `snapshot()` passa pelo mesmo gate. `.unreadable` (permissão/IO) ≠ `.invalid` (não restaurar backup por cima de lock bom).
- **Evidência não degrada**: entrada nova só substitui se tem `source` e não perdeu o hash; toda mudança grava `recovery_history` (`evidence-change`, antes/depois). Lacunas do lock são preenchidas pela evidência das entradas ainda no lock. `folder_hash` só do depósito canônico.
- **Guards**: lock esvaziado com baseline>0 = `shrunk`; scan com root obrigatório ausente (depósito) ou base de plugins ilegível aborta sem tocar no banco; scan vazio e queda >50% (inventário ≥10) recusados (`allowShrink` explícito); sequência decisiva movida da UI para `Database.applyScan` (testada).
- **SQLite**: bind com tamanho explícito (NUL), `busy_timeout`, rollback de migração, `close_v2`; temas por pasta fora do DELETE do scan; exposure/compat/theme na migração v3; `exposure.content_hash` reservado.
- **safeEdit**: escreve no alvo do symlink, preserva permissões, não grava lock "vazio" se o formato mudou no meio.
- **Rejeitados (falsos)**: "actor liberado durante await" (retido pela chamada), "path duplicado em exposure" (path é único), `json_extract` ausente (macOS tem), `..` como nome vindo do filesystem (POSIX não devolve).
- **Pendente (ciclos B–E)**: restauração com `skillFolderHash` ≠ bytes instalados; origem herdada por nome de pasta precisa de confirmação na restauração; tema por (pasta, ferramenta); `exposure.scanned_at`; preencher `content_hash`; falha de listagem entre pré-checagem e scan (janela mínima); UI para `acceptLockBaseline`/`allowShrink`.

## Medição real nesta máquina (`swift run skillctl doctor`, 2026-10-12)
- Lock ok (40 entradas), 0 órfãs, 89 pastas sem entrada; inventário (depósito + `~/.claude` + `~/.codex` + plugins): 1357 skills, 1500 exposições (`real` 1286, `copy` 200, `symlink` 14); 96 com problema grave (muitas são pastas de plugin sem SKILL.md, e `synced`).
- **Verificação de restauração é viável**: o tree SHA local (`GitTree`) reproduz o `skillFolderHash` do lock em **38 de 40** skills. Divergem `codex-subagents` e `prompt-master` (provável arquivo excluído pelo instalador): tratar como "não verificado", não "ruim".
- Links quebrados nos roots padrão: nenhum (os 129 do incidente estão nos harnesses fora da lista fixa → ciclo B).

## Medição real após o ciclo B (`swift run skillctl doctor --baseline 40`, 2026-10-12)
- Catálogo upstream `vercel-labs/skills@13e4063`: **79 ferramentas** (igual ao seu censo); **69 com diretório global presente** aqui; **8 candidatos fora do catálogo** (ex.: `~/.kilocode/skills`, `.codewhale`, `.cua-driver`, `.dsh`, `.fx`, `.lmstudio`) — só propostos.
- Inventário 1985 skills / 6474 exposições (`symlink` 3246, `real` 2628, `copy` 600). **Os "200 copy" da medição anterior eram alias do root `~/.claude/skills`** (bug achado por 4 revisores; corrigido: root symlink ⇒ `symlink`, `copy` exige diretório distinto + mesmo nome + mesmo conteúdo).
- Links quebrados agora aparecem onde estão: `devin=3`, `cursor=3`, `zcode=2` e 1 em ~45 outras ferramentas (o padrão do incidente). Lock ok (40), 0 órfãs, 38/40 hashes conferem.
- `synced` é um balde de plugins do sincronizador (marcador `.bucket-*`) dentro do depósito: classificado `CONTAINER`, não "skill ruim".

## Rodada 2 multi-modelo (Codex astra xhigh, agy gemini-3.1-pro-high, Devin swe-2-max, Cursor ask, omp deepseek-4.1 max, Hermes ultra, Muse, Grok 4.6, pi glm-5.3 max) — aplicada
Consenso corrigido: alias de root ≠ cópia; proveniência sem `includeLost` no lock suspeito; hash só combina com a MESMA evidência; aceite de encolhimento preso ao número aprovado; guard do depósito canônico; `GitTree` (symlink ilegível, leitura em blocos, bit executável só do dono, EOF do `FileHandle`); `pluginRoots` com `errorHandler` e roots obrigatórios; `skill_compat` por tipo e `target_dir`; `user_version` futuro recusado; `left-lock` registrado; backup valida os bytes copiados; dot-dirs reais; raiz opcional symlink quebrado = ilegível; arquivo solto não é skill; `newerVersion` antes de validar entradas; `doctor` com baseline e códigos de saída.
Rejeitado/adiado: NFC×NFD nos nomes (sem caso real); cache de hash por mtime (otimização, ciclo C); tema por ferramenta (rework, fora do B); `ScanRefused.empty` sem caminho de aceite (restaurar o depósito primeiro); estado `HashResult` separando "grande demais" de "ilegível" (hoje ambos = não verificado).

## Lançadores do `skills` e plano de links (medição real, 2026-10-12)
- Instalado: `skills 1.7.2` via **Homebrew** (`/opt/homebrew/bin/skills`); runners presentes: `npx` (o shell do usuário o passa por `socket`), `bunx`, `pnpm dlx`. O shell do usuário envolve npx/pnpm/bun em funções de segurança (`socket`): um `Process` do Swift as contornaria, por isso o app prefere binário instalado e, para runner, usa `socket npx` e exige confirmação.
- O CLI **pula** skills com YAML inválido (`description` com `: ` sem aspas): achado real em `~/.config/devin/skills/w11arm-vm-access`. O app agora marca `YAML_INVALID`.
- `skillctl plan`: dos links quebrados, **0 podem ser reapontados** e 57 não têm destino no depósito: `orchestration×52`, `visual-regression-testing×2`, `qt-qml-patterns×2`, `plugin-creator×1`. Não existe cópia de `orchestration` na máquina ⇒ restauração impossível; a ação é **remover os links** (coleção "ecc" que o usuário removeu), com plano, confirmação e desfazer.

## PENDENTE da revisão pi (glm-5.3 max, 2026-10-12) — aplicar na próxima sessão, nesta ordem
Nenhuma CRÍTICA. Verificar cada item no código antes de aplicar.
1. **ALTA** `probeVersion` (`SkillsCLI.swift`): `readDataToEndOfFile` bloqueia se um neto segura o stdout; reescrever sobre `ProcessRunner.run(timeout: 15)` e chamar `discover` dentro do `Task.detached` (senão congela a UI).
2. **ALTA** `Restore.apply`: rodar `inspectSource` no **staging** (depois do `copyItem`, antes do `moveItem`), não só na origem (TOCTOU com `allowUnverified`).
3. **ALTA** `Database.restoreCandidates`: casar também por `local_hash == hash do lock` (cópia renomeada, ex.: `~/.codex/bar` = skill perdida `foo`); destino continua `depot/<nome do lock>`; mover o SELECT para fora do loop.
4. MÉDIA Frontmatter: `description: "texto" # nota` é YAML válido e hoje vira `YAML_INVALID` (falso positivo) — tratar aspas fechadas antes de ` #`.
5. MÉDIA `GuardedRun`: encolhimento parcial de lock pequeno passa (update deixa 1 de 3); pós-check com `previousCount: n` só vale como suspeito se `count < allowedMin`.
6. MÉDIA apagar `skills.db` perde `lock_evidence`, baseline, `approved_root`, `skill_compat`: exportar a evidência como manifesto JSON no `Backup` (ciclo C) e/ou alertar quando há exposições e `skill_compat`/aprovações estão vazios.
7. MÉDIA política de dot-dirs: scanner inventaria `.clawness`, mas `Restore.safeName` a rejeita e `planExpose` recusa com motivo errado; aceitar ponto inicial exceto prefixos de staging (`.restore-`, `.sm-`, `.tmp-`).
8. BAIXA: aspas escapadas/dobradas no YAML; `choose` ignora binário confiável sem versão; sobra `.sm-restore-*` após crash (limpar no início de `apply`).
UI: estender `Pending` (preso ao valor visto) para `allowDownloading`, `trustProjectLocal`, `allowUnverified` e aprovação do plano de links; sempre `recordLinkResult` + mostrar `Result.refused`; desfazer via `undoableLinkSteps`/`markLinkSteps`; tela de log.
Testes que faltam: neto segurando o pipe no probe; `# comentário` no frontmatter; restauração por cópia renomeada; `GuardedRun` com lock `.unreadable`; desfazer parcial.
Pi: `opencode-go/glm-5.3` bate em limite de uso (429); use `nvidia/z-ai/glm-5.3` em **primeiro plano** (~10 min).

## Rodada 3 de revisão externa (Codex astra xhigh + Cursor ask, sobre UI-B/ciclos C e E; prompt em `docs/review-prompt-2.md`, só no disco) — aplicada
Verificado no código e corrigido, com teste por item: ações de links agora filtram pela IDENTIDADE do item (`realPath == item.key`), não só pelo nome da pasta; link compartilhado comparado por caminho CANÔNICO (pai resolvido + nome); desfazer por `batch` (migração v6), não por segundo; inverso de desfazer recusa raiz que virou alias do depósito; `importState` valida `approved_root` (absoluto, sem `..`, existe, não é `/` nem HOME) e importa histórico `link-*` como `imported` (nunca desfazível); `approveProject` recusa pasta que CONTÉM o depósito; reconstrução do lock compara o item aprovado byte a byte com o de agora e publica o `create` com `link(2)` (atômico, sem sobrescrever); `LockFile.restore` exige snapshot com manifesto (backup antigo só com `allowUnverified` e aviso), recusa manifesto ilegível, symlink no snapshot e arquivo ambíguo; YAML valida escapes (`\q` inválido, `\uXXXX`/`\xNN` decodificam); comandos do CLI só para skill global pura do depósito (plugin/projeto/perdida com o mesmo nome removeria a errada) e um comando por vez.
Não aplicado/aceito: lock `.shrunk` continua reconstruível (é o caso de uso: acrescenta a um lock válido, com backup); aspas em várias linhas (YAML permite); `mode` no manifesto não é conferido (baixa); `setRestriction`/`setTheme` podem publicar lista de um rescan em voo (janela estreita, baixa); `loadDetail` com `try?` (baixa); `probeVersion` não cancela o Task no timeout (o runner mata o filho).
Limite conhecido: revogar uma pasta apaga a linha; importar um estado ANTIGO reativa aprovação revogada depois dele (só passa se o caminho for uma pasta real válida).

## `skills remove -a <ferramenta>` NÃO é "tirar só desta ferramenta" (sandbox, HOME descartável, skills 1.7.2, 2026-10-12)
`skills add ./src -g -a claude-code -a cursor` → "universal: Cursor" (lê `~/.agents/skills` direto, sem link) e "symlinked: Claude Code" (link em `~/.claude/skills`). Depois: `remove demo -g -a cursor` → "Successfully removed" mas NADA muda (universal não tem link); `remove demo -g -a claude-code` → apagou o link **e a pasta global e a entrada do lock**, mesmo com o Cursor ainda dependendo dela. Conclusão: nunca usar `-a` para "desmarcar uma ferramenta". Para isso o app remove só o SYMLINK da ferramenta (`LinkOps`, com plano/desfazer); o lock não guarda lista de agentes (entrada tem `source`, `sourceType`, `sourceUrl`, `skillFolderHash`...), então remover o link não dessincroniza nada. Ferramenta universal não tem como "desmarcar" por skill.

## `skills add` com UM destino grava a pasta REAL na ferramenta, sem depósito (Alpine 3.24.2, skills 1.7.2, 2026-10-17)
Visto num Linux real (`scripts/linux-home/`, `probe-claude-only.sh`) e confirmado no código (`cli.mjs`: `uniqueDirs.size <= 1` →
`installMode = "copy"`): `skills add anthropics/skills -g -y -s pdf -a claude-code` cria `~/.claude/skills/pdf` como **pasta real**
e nada em `~/.agents/skills`; a entrada vai para o lock global normalmente, e `skills ls` a mostra instalada. Com dois destinos
distintos (ex.: `-a claude-code codex`) volta ao depósito + atalho. `--copy` para uma ferramenta universal grava no próprio
depósito. Consequência no app: lock sem pasta no depósito ≠ órfã/perdida (`Drift.elsewhere`, `RestoreCandidate.outsideDepot`);
só é "perdida" com atalho quebrado de mesmo nome (prova de que vivia no depósito). Decisão do usuário: copiar para o depósito
só por clique confirmado, nunca em lote.

## Como reverificar (read-only)
- `swift run skillctl plan` (simulação do reparo de links; nada é aplicado).
- `swift run skillctl doctor [--baseline N]` (mesmo código do app, não escreve nada; sai 1 se o lock não estiver `.ok`).
- `gh repo view <repo> --json pushedAt,...`; `gh api "repos/<r>/contents/<path>" -H "Accept: application/vnd.github.raw"`
- Quebrados por harness: `find ~ -maxdepth 3 -path "*/skills/*" -type l -xtype l -printf "%h\n" | sort | uniq -c | sort -rn`
- Drift do lock: `comm -23 <(grep -oE '^    "[^"]+": \{' ~/.agents/.skill-lock.json | sed -E 's/^    "([^"]+)".*/\1/' | sort) <(ls ~/.agents/skills | sort)`

## Achados corrigidos (ciclo 2)
XDG no caminho do lock · `try?` engolindo erro no ingest · duplicação claude×agents · plugins não escaneados · guard de integridade do lock.

## Achados do Codex (revisão externa, verificados no código) — corrigidos no ciclo 3
- **ALTA** `drift()` usava `try? … ?? []`: depósito ilegível virava "tudo órfão" e `repairOrphans` apagaria o lock inteiro (= o incidente). Agora propaga erro e `repairOrphans` recusa (`massLoss`) quando >50% das entradas estão órfãs: nesse caso o caminho é restaurar, nunca podar (o lock é o dado de recuperação).
- **ALTA** scan com root ilegível substituía o inventário → `SkillScanner.unreadable` + app aborta o ingest e loga.
- **ALTA** lock suspeito virava `origins = [:]` (tudo "local") → app só ingere com `integrity() == .ok`; backup diário só de lock válido.
- **ALTA** backup via `copyItem` copiava o symlink, não os bytes → agora grava `Data` do destino.
- **MÉDIA** `keep=0` podava o backup recém-feito; nomes colidiam no mesmo segundo; snapshot parcial → `keep>=1`, sufixo UUID, staging `.tmp-*` + rename, `reason` sanitizado, prune nunca remove o snapshot corrente (bug achado pelo teste).
- **MÉDIA** TOCTOU no `safeEdit` → recusa gravar se o arquivo mudou durante a edição (janela residual mínima; `flock` se virar problema).
- **BAIXA** rollback engolia erro → reporta ambos.
- `folder_hash` agora persistido (vem de `skillFolderHash` do lock).
### Ainda aberto (ordem de risco)
1. **Restauração verificada**: `skillFolderHash` é tree SHA do Git, NÃO hash do SKILL.md; o instalador exclui arquivos e desreferencia symlinks, então a cópia instalada pode não reproduzir a tree → comparar com cuidado, staging privado, nunca sobrescrever reinstalação concorrente, hash ausente/divergente bloqueia restauração automática. Não aceitar aliases do depósito como "cópias independentes".
2. Persistir entrada completa do lock separada do inventário (para recuperar origem de skills ausentes).
3. Temas persistidos somem no próximo scan (preservar metadados não produzidos pelo scan).
4. Concorrência real com `npx skills` (sem lock de arquivo cooperativo upstream).
## Revisão de arquitetura (Codex, 2ª rodada) — verificada
- **Aplicado**: snapshot vazio/arquivo ausente agora falha; falha de backup no app vai para o log; `integrity()` trata `version>3` como não-ok (`newerVersion`); roadmap reordenado (A–E em `ROADMAP.md`).
- **Política**: nunca podar entrada do lock só porque a pasta sumiu, mesmo <50% — poda só com aprovação explícita por entrada (a UI deve confirmar).
- **Dedupe**: deduplicar *conteúdo* é certo; descartar a relação conteúdo×harness (hoje em `SkillScanner.scan`) impede auditoria/reparo → tabela `exposure` (ciclo B).
- **NUNCA editar automaticamente**: config desconhecida/versão não suportada/formato inferido pela extensão; credenciais, `.env`, permissões, hooks, comandos executáveis; manifestos/caches de plugins/marketplaces; symlink cujo destino escape dos roots aprovados ou mude durante a operação; campos/comentários que o parser não preserve; links quebrados ou skills protegidas só por "parecerem obsoletos". Configs de projeto: só roots escolhidos explicitamente; não varrer o HOME inteiro nem executar ferramentas para descobrir config.
- **Descoberta de harnesses**: usar o registro upstream (`vercel-labs/skills/src/agents.ts`: caminhos fora da heurística, roots compartilhados, XDG, overrides por env) como fonte de *caminhos*; ele NÃO prova o formato das configs (caminho de skills ≠ contrato de config).
- **Lock upstream tem mais campos** (`ref`, `pluginName`…) que os documentados aqui; o instalador exclui arquivos, desreferencia links e tem transformações por agente.
- **Pontos cegos assumidos**: a causa do incidente (quem apagou as 44 pastas) segue só *relatada*; contagens locais são documentais (não recenseei os ~79 harnesses); `integrity()` não valida cada entrada nem perdas graduais <50%; `.system` é ignorado pelo scan; `synced` pode ser container; parser YAML mínimo; sem fixtures por plataforma nem testes de interrupção/medidas de tempo.
- **Portabilidade**: os comandos de reverificação usam `find -xtype/-printf` (aqui `find` é `bfs`; no BSD find do macOS não existem) e regex sobre o JSON — válidos só nesta máquina. O app deve usar o parser, não shell.
- Domínio de falha: não há garantia contra perda simultânea do banco e dos backups; recuperação exige cópia verificada em domínio independente.

Revisão de arquitetura/roadmap (1ª tentativa): cursor-agent `-p --trust --mode plan` retornou saída VAZIA; gemini/opencode inutilizáveis → pedida ao Codex.
