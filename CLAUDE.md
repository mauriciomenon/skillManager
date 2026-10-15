# SkillManager — orientação (leia antes de mexer)

App macOS (SwiftUI + SwiftPM). `SkillCore` = toda a lógica, sem UI e sem deps; `SkillManagerApp` = UI fina. Fatos verificados e riscos: `docs/research.md`. Plano: `ROADMAP.md`.

## Comandos
- `swift build` · `swift test` (Swift Testing; testes focados em regressão, não cobertura total)
- Saída do build é longa: filtre com `grep -E "error:|Build|passed|failed"`.

## Invariantes (não quebre)
1. **Toda escrita em arquivo de terceiros** (lock do npx skills, configs de harnesses, SKILL.md) passa por `Backup.safeEdit` (backup ISO antes, escrita atômica).
2. **Nunca espelhar nem duplicar** `~/.agents/skills` (depósito canônico). O app só lê, repara links e edita no lugar.
3. **Lock**: caminho via `LockFile.standard()` (respeita `XDG_STATE_HOME`). Rodar `integrity()` antes de qualquer `npx skills add/update/remove`; se != `.ok`, parar.
3b. **Deposito ilegivel ≠ vazio; muitas órfãs ≠ drift.** Nunca `try?` em inventário de disco. `repairOrphans` recusa >50% órfãs (restaurar, não podar). Scan com root ilegível ou lock suspeito NÃO substitui o inventário.
3c. **Modelo de instalação** (decisão do usuário): padrão = **global + symlink** (conteúdo único em `~/.agents/skills`). Projeto (`<proj>/.<tool>/skills`) é separado do global e pode ser symlink OU cópia real. Skill pode ser **restrita a ferramentas** (`skill_compat`, ex.: `.clawness` só Claude): expor fora da lista = `incompatibleExposures()`. `tool='agents'` é armazenamento, não harness. Dedupe vale para *inventário*; cada caminho fica em `exposure`.
3d. **Catálogo de harnesses** (`HarnessCatalogData.swift`) é GERADO (`scripts/gen-harness-catalog.mjs` a partir do upstream): não edite; correções locais vão em `Harnesses.supplement`. É allowlist de CAMINHOS, não de formato de config. Uma raiz por ferramenta (caminhos compartilhados não são deduplicados: `exposure` é por (caminho, ferramenta)); só o INVENTÁRIO deduplica. Candidatos `~/.<x>/skills` fora do catálogo e projetos só entram por `approved_root` (aprovação do usuário); nunca varrer o HOME.
3e. Aceites do usuário (`acceptLockBaseline`, `shrinkApprovedTo`) são presos ao número que ele viu. `skillctl doctor` é somente leitura (não abre o banco do app).
3f. **DELEGAR, NÃO POSSUIR** (princípio do usuário): o app usa o que já existe e facilita; nunca vira dono do conteúdo nem cria um segundo estado para sincronizar. Instalar/atualizar/remover = o CLI `skills` (`SkillsCLI`/`GuardedRun`: descobre e valida TODOS os lançadores — projeto local, brew, bun, pnpm, npm global, depois runners npx/bunx/pnpm dlx, que baixam código e só rodam com confirmação e, para npx, via `socket` como o shell do usuário; versões divergentes são reportadas; argumentos validados contra injeção de opção). Expor/consertar/remover = só **symlinks** (`LinkOps`: plano → aprovação → aplicação revalidada, com desfazer). Pasta real (cópia idêntica, pasta própria de ferramenta) só sai para o **lixo do app** (`AppTrash`: `trash/` + diário `journal.jsonl` fora do banco, Devolver; nunca a Lixeira do macOS, nunca apagar), revalidada no disco e nunca dentro da pasta global. Config de ferramenta = só Claude, Codex e as famílias de `ToolConfig.jsonFamilies`, edição textual mínima; formato que o leitor não entende inteiro = recusa. Restaurar = copiar (clone APFS) de uma cópia real que o **hash do lock** prova ser a certa (`Restore`), sem sobrescrever. Backup = arquivos pequenos e validados (lock/configs); o conteúdo das skills já vive no upstream (lock) ou no depósito. O SQLite é índice/histórico: apagar `skills.db` nunca pode perder skill nem lock.
4. SQLite é a única fonte de estado **do app** (índice, evidência, histórico, aprovações); só o actor `Database` o toca. Sem `try?` em escrita no banco.
5. Scan sempre fora da main thread; dedupe por caminho real (`~/.claude/skills` é symlink p/ `~/.agents/skills`).

## Armadilhas do ambiente
- Hook guard bloqueia `$VAR`, `python -c`, redirect fora do projeto e `find -exec test`. Use comandos literais, `comm <(..) <(..)` e `find -xtype l`.
- Hooks comprimem saídas longas ("compressed N lines"): peça agregados (`sort | uniq -c`), não listas.
- `Database.db` é `nonisolated(unsafe)` só por causa do `deinit` (Swift 6).
