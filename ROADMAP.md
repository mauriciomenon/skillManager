# SkillManager — roadmap (ciclos XP curtos)

Stack: SwiftUI (macOS 14+) + SwiftPM. Core sem UI (`SkillCore`), SQLite do sistema (sem dependências), actor único para o banco, scan em `Task.detached`.
Princípios: toda escrita em arquivo de terceiros via `Backup.safeEdit`; **nunca espelhar** `~/.agents/skills`; **nunca depender do lock estar íntegro** (teste decisivo: apagar/corromper o lock numa fixture e ainda inventariar, achar ausências, consultar origens conhecidas e recuperar backup verificado).

## Feito
- Ciclo 0: esqueleto (`Database`, `Store`, `LockFile`, `Backup`, `SkillScanner`, `Lint`, `Search`, `Themes`, app mínimo)
- Ciclo 1–2: XDG no lock, dedupe de roots, scan de plugins, `integrity()`, ingest sem `try?`
- Ciclo 3 (revisão externa Codex): `drift` propaga erro, `repairOrphans` recusa perda em massa, backup por bytes com staging/prune seguro, `safeEdit` detecta mudança concorrente, snapshot vazio/ausente falha, app só ingere com lock `.ok` e roots legíveis, `folder_hash` persistido

## Próximos 5 ciclos (ordem por risco — recomendação Codex, verificada)
| # | Entrega | Fecha quando |
|---|---|---|
| A | **Persistência de recuperação**: tabela `lock_evidence` (última entrada boa por skill, com ref/pluginName/campos extras) e `recovery_history` durável (origem, destino, evidência, backup, estado antes/depois, resultado, erro). Scan independente do lock. Preservar metadados (tema) entre scans. Origem/hash chaveados por identidade, não só por nome. `lock_count` atômico com o ingest. | lock ausente/inválido e root ilegível não apagam evidência nem impedem mostrar o último estado conhecido |
| B | **Descoberta somente leitura**: catálogo versionado de harnesses (allowlist: ferramenta, versões verificadas, caminhos por plataforma, env/XDG, escopo, capacidade ler/backup/editar-campo); heurística `~/.<x>/skills` só gera *candidatos*; tabela `exposure` (conteúdo × harness × link) — hoje o dedupe descarta a relação, o que impede auditoria; scan de `.system` e containers (`synced`). | contagens preservam links, aliases, cópias e escopos sem duplicar conteúdo |
| C | **Backup verificável**: manifesto (hash local, tipo, permissões, destino dos links), detectar backup incompleto, restauração em ambiente isolado, retomar operação interrompida. Backups de conteúdo independentes do lock, sem depósito espelhado. | recuperar com lock ausente |
| D | **Restauração controlada + reparo de links**: staging privado, bloquear com hash ausente/divergente, nunca sobrescrever reinstalação concorrente, preservar links ambíguos, registrar cada operação; `skillFolderHash` = tree SHA do Git ≠ bytes instalados. | nenhuma sobrescrita concorrente; tudo no histórico |
| E | **Reconstrução aprovada do lock** + integração com `npx skills` (versão conhecida, backup prévio, verificação posterior, conflitos visíveis). Só com proveniência conhecida; nunca inventar origem/hash. | usuário aprova diff antes de gravar |

Tela mínima de evidências/histórico acompanha A–E.

### Instalação por escopo e por ferramenta (requisito do usuário, 12/10)
- Padrão: **global + symlink**. Projeto separado do global, com symlink **ou cópia real** (escolha por skill/projeto).
- Skills que só funcionam em algumas ferramentas (ex.: `.clawness`, só Claude): política em `skill_compat`; o app **sinaliza e oferece remover** exposições fora da lista, e nunca instala/linka nelas por padrão.
- Já no schema (ciclo A): `exposure` (path, tool, scope, project_root, mode, real_path), `skill_compat`, `SkillScanner.exposures`, `incompatibleExposures()`. Falta: descobrir projetos (roots explícitos), detectar *cópia idêntica* por hash (mode `copy`), operações de converter copy↔symlink com backup, e UI de escopo.

## Depois
Editor de SKILL.md e de configs (só campos conhecidos, ver lista NUNCA-editar em `docs/research.md`), skills protegidas (superpowers, ponytail, surgical-patch, i-have-adhd, coderabbit-review, systematic-debugging, external-model-audit-coordinator), bom×ruim, orçamento de contexto, gráficos, log na UI, botão Atualizar, convenções configuráveis, busca com slider de fuzziness.
