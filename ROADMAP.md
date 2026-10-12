# SkillManager — roadmap (ciclos XP curtos)

Stack: SwiftUI (macOS 14+) + SwiftPM. Core sem UI (`SkillCore`), SQLite do sistema (sem dependências), actor único para o banco, scan em `Task.detached`. CLI somente leitura: `swift run skillctl doctor`.
Princípios: toda escrita em arquivo de terceiros via `Backup.safeEdit`; **nunca espelhar** `~/.agents/skills`; **nunca depender do lock estar íntegro** (teste decisivo: apagar/corromper o lock numa fixture e ainda inventariar, achar ausências, consultar origens conhecidas e recuperar backup verificado).

## Feito
- **0 Esqueleto**: `Database`, `Store`, `LockFile`, `Backup`, `SkillScanner`, `Lint`, `Search`, `Themes`, app mínimo.
- **1–3 Endurecimento**: XDG no lock, dedupe, plugins, `integrity()`, lock como entrada não confiável (validação de chaves/entradas/tamanho, leitura única), backup por bytes com staging, `safeEdit` com detecção de mudança, guards (root obrigatório, shrink, vazio).
- **A Recuperação**: `lock_evidence` (não degrada, rastro em `recovery_history`), `applyScan` no core (testado), temas por (pasta, tipo), scan independente do lock.
- **Pendências conhecidas**: `GitTree` (tree SHA do Git = `skillFolderHash`; **38/40 conferem** na máquina real), `verified`/`origin_inherited`, exposições `symlink`/`real`/`copy`, scanner de passada única, erros tipados (`ScanRefused`) + confirmação na UI presa ao número aprovado, `skillctl doctor`.
- **B Catálogo e escopo**: 79 harnesses gerados do upstream (`scripts/gen-harness-catalog.mjs` → `HarnessCatalogData.swift`), uma raiz por ferramenta (relações compartilhadas preservadas), `exposure` por (caminho, ferramenta) com `kind` e `target_dir`, `skill_compat` por tipo, `.system` como root próprio, contêiner `synced`, dot-dirs reais inventariados, candidatos fora do catálogo só **propostos**, `approved_root` (candidatos e projetos aprovados pelo usuário), guard do depósito canônico separado do total, backup do lock valida os bytes copiados.

- **Ações que delegam (D-núcleo)**: `SkillsCLI`/`GuardedRun` (lançadores validados, backup do lock antes, lock conferido depois), `LinkOps` (consertar/expor/remover symlinks com plano, revalidação e desfazer), `Restore` (cópia verificada pelo hash do lock, sem sobrescrever), lint de YAML estrito (o CLI pula a skill), `skillctl plan` (simulação). Falta ligar à UI.

- **UI-B (parcial, no app)**: 3 colunas (filtros com contagem · lista deduplicada por caminho real · detalhe), tema aplicado a toda a tela (padrão = nativo), `Catalog` no core (skill perdida = 1 item), ações com plano → aprovação → aplicação → desfazer (remover links fora da regra, reapontar/remover quebrados), editor da regra "só estas ferramentas", tela "Perdidas do depósito" (restaurar cópia verificada). `scripts/package_app.sh` gera `build/SkillManager.app`; backup JSON do estado (`skillctl state-backup|state-restore`). Filtros combináveis + seleção em massa + correções automáticas (plano agregado aprovado de uma vez); tela de pastas (candidatas fora do catálogo e projetos: aprovar só o que o app propôs, revogar). Instalar/atualizar/remover pelo CLI `skills` na UI (comando exato + lançador/versão aprovados antes; `GuardedRun` confere/backup/restaura o lock; relatório). Nomes com ponto inicial (`.clawness`) aceitos. **Falta**: tela de histórico/log, ciclo C (backup verificável com manifesto), E (reconstrução aprovada do lock), itens baixos do pi (YAML aspas escapadas, `choose` sem versão).

## Próximos
| # | Entrega | Fecha quando |
|---|---|---|
| UI-B | Telas: catálogo (quais ferramentas veem cada skill, restrição `skill_compat`), candidatos para aprovar/revogar, projetos, `incompatibleExposures` com ação "remover link" (com backup) | o caso ".clawness só Claude" aparece como alerta acionável |
| C | **Backup verificável**: manifesto (hash local, tipo, permissões, destino dos links), detectar backup incompleto, restauração em ambiente isolado, retomar operação interrompida; cache de hash por (path, tamanho, mtime) | recuperar com lock ausente |
| D | **Restauração controlada + reparo de links**: candidata = cópia com `verified=1` (tree SHA == lock) ou backup; staging privado; nunca sobrescrever reinstalação concorrente; preservar links ambíguos; tudo no `recovery_history`; converter `copy`↔`symlink` | nenhuma sobrescrita concorrente |
| E | **Reconstrução aprovada do lock** + integração com `npx skills` (versão conhecida, backup prévio, verificação posterior) | usuário aprova o diff antes de gravar |

Depois: editor de SKILL.md e de configs (só campos conhecidos, ver "NUNCA editar" em `docs/research.md`), skills protegidas (superpowers, ponytail, surgical-patch, i-have-adhd, coderabbit-review, systematic-debugging, external-model-audit-coordinator), bom×ruim, orçamento de contexto, gráficos, tela de log, botão Atualizar, convenções configuráveis, busca com slider de fuzziness, tema por ferramenta.

### Instalação por escopo e por ferramenta (requisito do usuário)
- Padrão: **global + symlink**. Projeto separado do global, com symlink **ou cópia real**. Projetos só entram por aprovação explícita (`approved_root`); o app nunca varre o HOME.
- Skills restritas a algumas ferramentas (ex.: `.clawness`, só Claude): `skill_compat` por (pasta, tipo); `incompatibleExposures()` aponta toda ferramenta que a enxerga fora da lista — inclusive as 23 "universais" que leem `~/.agents/skills` direto.
