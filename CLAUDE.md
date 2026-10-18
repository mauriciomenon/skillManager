# SkillManager - orientacao (leia antes de mexer)

App macOS (SwiftUI + SwiftPM). `SkillCore` = toda a logica, sem UI e sem deps; `SkillManagerApp` = UI fina. Fatos verificados e riscos: `docs/research.md`. Plano: `ROADMAP.md`.

## Regra do usuario: documentos so em ASCII
Nunca emoji, acento, cedilha nem tipografia especial (aspas curvas, travessao, setas, simbolos de tecla) em .md/.txt.
Escreva "nao", "->", "Shift-Cmd-C". Antes de commitar docs: `python3 -I .local/ascii_docs.py` (pasta so local) (sai 1 se achar; `--fix` converte).

## Comandos
- `swift build` - `swift test` (Swift Testing; testes focados em regressao, nao cobertura total)
- Saida do build e longa: filtre com `grep -E "error:|Build|passed|failed"`.

## Invariantes (nao quebre)
1. **Toda escrita em arquivo de terceiros** (lock do npx skills, configs de harnesses, SKILL.md) passa por `Backup.safeEdit` (backup ISO antes, escrita atomica).
2. **Nunca espelhar nem duplicar** `~/.agents/skills` (deposito canonico). O app so le, repara links e edita no lugar.
3. **Lock**: caminho via `LockFile.standard()` (respeita `XDG_STATE_HOME`). Rodar `integrity()` antes de qualquer `npx skills add/update/remove`; se != `.ok`, parar.
3b. **Deposito ilegivel != vazio; muitas orfas != drift.** Nunca `try?` em inventario de disco. `repairOrphans` recusa >50% orfas (restaurar, nao podar). Scan com root ilegivel ou lock suspeito NAO substitui o inventario.
3c. **Modelo de instalacao** (decisao do usuario): padrao = **global + symlink** (conteudo unico em `~/.agents/skills`). Projeto (`<proj>/.<tool>/skills`) e separado do global e pode ser symlink OU copia real. Skill pode ser **restrita a ferramentas** (`skill_compat`, ex.: `.clawness` so Claude): expor fora da lista = `incompatibleExposures()`. `tool='agents'` e armazenamento, nao harness. Dedupe vale para *inventario*; cada caminho fica em `exposure`.
3d. **Catalogo de harnesses** (`HarnessCatalogData.swift`) e GERADO (`scripts/gen-harness-catalog.mjs` a partir do upstream): nao edite; correcoes locais vao em `Harnesses.supplement`. E allowlist de CAMINHOS, nao de formato de config. Uma raiz por ferramenta (caminhos compartilhados nao sao deduplicados: `exposure` e por (caminho, ferramenta)); so o INVENTARIO deduplica. Candidatos `~/.<x>/skills` fora do catalogo e projetos so entram por `approved_root` (aprovacao do usuario); nunca varrer o HOME.
3e. Aceites do usuario (`acceptLockBaseline`, `shrinkApprovedTo`) sao presos ao numero que ele viu. `skillctl doctor` e somente leitura (nao abre o banco do app).
3f. **DELEGAR, NAO POSSUIR** (principio do usuario): o app usa o que ja existe e facilita; nunca vira dono do conteudo nem cria um segundo estado para sincronizar. Instalar/atualizar/remover = o CLI `skills` (`SkillsCLI`/`GuardedRun`: descobre e valida TODOS os lancadores - projeto local, brew, bun, pnpm, npm global, depois runners npx/bunx/pnpm dlx, que baixam codigo e so rodam com confirmacao e, para npx, via `socket` como o shell do usuario; versoes divergentes sao reportadas; argumentos validados contra injecao de opcao). Expor/consertar/remover = so **symlinks** (`LinkOps`: plano -> aprovacao -> aplicacao revalidada, com desfazer). Pasta real (copia identica, pasta propria de ferramenta) so sai para o **lixo do app** (`AppTrash`: `trash/` + diario `journal.jsonl` fora do banco, Devolver; nunca a Lixeira do macOS, nunca apagar), revalidada no disco e nunca dentro da pasta global. Config de ferramenta = so Claude, Codex e as familias de `ToolConfig.jsonFamilies`, edicao textual minima; formato que o leitor nao entende inteiro = recusa. Restaurar = copiar (clone APFS) de uma copia real que o **hash do lock** prova ser a certa (`Restore`), sem sobrescrever. Backup = arquivos pequenos e validados (lock/configs); o conteudo das skills ja vive no upstream (lock) ou no deposito. O SQLite e indice/historico: apagar `skills.db` nunca pode perder skill nem lock.
4. SQLite e a unica fonte de estado **do app** (indice, evidencia, historico, aprovacoes); so o actor `Database` o toca. Sem `try?` em escrita no banco.
5. Scan sempre fora da main thread; dedupe por caminho real (`~/.claude/skills` e symlink p/ `~/.agents/skills`).

## Armadilhas do ambiente
- Hook guard bloqueia `$VAR`, `python -c`, redirect fora do projeto e `find -exec test`. Use comandos literais, `comm <(..) <(..)` e `find -xtype l`.
- Hooks comprimem saidas longas ("compressed N lines"): peca agregados (`sort | uniq -c`), nao listas.
- `Database.db` e `nonisolated(unsafe)` so por causa do `deinit` (Swift 6).
