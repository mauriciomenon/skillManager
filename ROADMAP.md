# SkillManager — roadmap (ciclos XP curtos)

Stack: SwiftUI (macOS 14+) + SwiftPM. Core sem UI (`SkillCore`), SQLite do sistema (sem dependências), actor único para o banco, scan em `Task.detached`.
Regra: **toda escrita em arquivo de terceiros passa por `Backup.safeEdit`** (backup ISO antes, escrita atômica depois). Nunca espelhar nem duplicar o depósito `~/.agents/skills`.

## Feito (esqueleto)
- `Database` (WAL, migrações por `user_version`), `Store` (scan→tabelas, log cíclico, settings, snapshots p/ gráficos)
- `LockFile`: drift lock×pasta, reparo de órfãos preservando campos desconhecidos
- `Backup`: snapshot ISO, retenção configurável, diário por intervalo
- `Scanner`/`Lint`/`Budget`/`Search`/`Themes` (11 paletas)
- App mínimo: lista + troca de tema + rescan

## Ciclos seguintes (ordem sugerida)
1. **Incidente de 12/10 como requisito** — mapa harness→depósito: descobrir os ~79 harnesses (`~/.<x>/skills`), contar global/local/quebrado; **restaurar** skill sumida do depósito a partir de cópia real em outro harness/marketplace (com hash do lock); reparar symlinks quebrados (re-apontar ou remover); detectar `~/.agents/.skill-lock.json` ausente e reconstruir.
2. **Skills protegidas** (superpowers, ponytail, surgical-patch, i-have-adhd, coderabbit-review, systematic-debugging, external-model-audit-coordinator…): lista no banco; nunca removidas/sobrescritas sem confirmação; entram no backup sempre; alerta se sumirem.
3. Backup de listas/configs principais de outras ferramentas + restore; configuração (intervalo/quantidade) na UI.
4. Agrupar por origem/ferramenta/tema/tipo (plugin × pura) na UI; busca regex/fuzzy com slider de fuzziness.
5. Editor de SKILL.md (backup ISO antes de salvar) e edição de configs de outras ferramentas.
6. Bom × ruim (score: lint + tamanho + uso), orçamento de contexto com barra e top-N mais pesadas.
7. Gráficos (Swift Charts) de `stat_snapshot`; tela de log; botão "Atualizar" (`npx skills update`) em processo filho com saída no log.
8. Convenções de nome/tamanho configuráveis (hoje fixas em `Lint`).
