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

## Como reverificar (read-only)
- `gh repo view <repo> --json pushedAt,...`; `gh api "repos/<r>/contents/<path>" -H "Accept: application/vnd.github.raw"`
- Quebrados por harness: `find /Users/menon -maxdepth 3 -path "*/skills/*" -type l -xtype l -printf "%h\n" | sort | uniq -c | sort -rn`
- Drift do lock: `comm -23 <(grep -oE '^    "[^"]+": \{' ~/.agents/.skill-lock.json | sed -E 's/^    "([^"]+)".*/\1/' | sort) <(ls ~/.agents/skills | sort)`

## Achados corrigidos (ciclo 2)
XDG no caminho do lock · `try?` engolindo erro no ingest · duplicação claude×agents · plugins não escaneados · guard de integridade do lock.

## Achados do Codex (revisão externa, verificados no código) — corrigidos no ciclo 3
- **ALTA** `drift()` usava `try? … ?? []`: depósito ilegível virava "tudo órfão" e `repairOrphans` apagaria o lock inteiro (= o incidente). Agora propaga erro e `repairOrphans` recusa (`massLoss`) quando >50% das entradas estão órfãs: nesse caso o caminho é restaurar, nunca podar (o lock é o dado de recuperação).
- **ALTA** scan com root ilegível substituía o inventário → `Scanner.unreadable` + app aborta o ingest e loga.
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
Revisão de arquitetura/roadmap (SQLite × disco, descoberta dos harnesses): cursor-agent `-p --trust --mode plan` retornou saída VAZIA; gemini/opencode inutilizáveis → pedida ao Codex.
