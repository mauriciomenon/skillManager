# SkillManager - roadmap (ciclos XP curtos)

Stack: SwiftUI (macOS 14+) + SwiftPM. Core sem UI (`SkillCore`), SQLite do sistema (sem dependencias), actor unico para o banco, scan em `Task.detached`. CLI somente leitura: `swift run skillctl doctor`.
Principios: toda escrita em arquivo de terceiros via `Backup.safeEdit`; **nunca espelhar** `~/.agents/skills`; **nunca depender do lock estar integro** (teste decisivo: apagar/corromper o lock numa fixture e ainda inventariar, achar ausencias, consultar origens conhecidas e recuperar backup verificado).

## Feito
- **0 Esqueleto**: `Database`, `Store`, `LockFile`, `Backup`, `SkillScanner`, `Lint`, `Search`, `Themes`, app minimo.
- **1-3 Endurecimento**: XDG no lock, dedupe, plugins, `integrity()`, lock como entrada nao confiavel (validacao de chaves/entradas/tamanho, leitura unica), backup por bytes com staging, `safeEdit` com deteccao de mudanca, guards (root obrigatorio, shrink, vazio).
- **A Recuperacao**: `lock_evidence` (nao degrada, rastro em `recovery_history`), `applyScan` no core (testado), temas por (pasta, tipo), scan independente do lock.
- **Pendencias conhecidas**: `GitTree` (tree SHA do Git = `skillFolderHash`; **38/40 conferem** na maquina real), `verified`/`origin_inherited`, exposicoes `symlink`/`real`/`copy`, scanner de passada unica, erros tipados (`ScanRefused`) + confirmacao na UI presa ao numero aprovado, `skillctl doctor`.
- **B Catalogo e escopo**: 79 harnesses gerados do upstream (`scripts/gen-harness-catalog.mjs` -> `HarnessCatalogData.swift`), uma raiz por ferramenta (relacoes compartilhadas preservadas), `exposure` por (caminho, ferramenta) com `kind` e `target_dir`, `skill_compat` por tipo, `.system` como root proprio, conteiner `synced`, dot-dirs reais inventariados, candidatos fora do catalogo so **propostos**, `approved_root` (candidatos e projetos aprovados pelo usuario), guard do deposito canonico separado do total, backup do lock valida os bytes copiados.

- **Acoes que delegam (D-nucleo)**: `SkillsCLI`/`GuardedRun` (lancadores validados, backup do lock antes, lock conferido depois), `LinkOps` (consertar/expor/remover symlinks com plano, revalidacao e desfazer), `Restore` (copia verificada pelo hash do lock, sem sobrescrever), lint de YAML estrito (o CLI pula a skill), `skillctl plan` (simulacao). Falta ligar a UI.

- **UI-B (parcial, no app)**: 3 colunas (filtros com contagem - lista deduplicada por caminho real - detalhe), tema aplicado a toda a tela (padrao = nativo), `Catalog` no core (skill perdida = 1 item), acoes com plano -> aprovacao -> aplicacao -> desfazer (remover links fora da regra, reapontar/remover quebrados), editor da regra "so estas ferramentas", tela "Perdidas do deposito" (restaurar copia verificada). `scripts/package_app.sh` gera `build/SkillManager.app`; backup JSON do estado (`skillctl state-backup|state-restore`). Filtros combinaveis + selecao em massa + correcoes automaticas (plano agregado aprovado de uma vez); tela de pastas (candidatas fora do catalogo e projetos: aprovar so o que o app propos, revogar). Instalar/atualizar/remover pelo CLI `skills` na UI (comando exato + lancador/versao aprovados antes; `GuardedRun` confere/backup/restaura o lock; relatorio). Nomes com ponto inicial (`.clawness`) aceitos. Tela Historico e log. **Ciclo C (feito)**: cada snapshot grava `.manifest.json` (SHA-256, tamanho, modo, destino de links); `Backup.verify` acusa faltando/alterado/sobrando; `rehearse` ensaia a restauracao em pasta temporaria; `LockFile.restore` recusa snapshot que nao confere; o backup diario e refeito na hora se o ultimo nao prova estar completo; aba Backups (verificar, ensaiar, restaurar lock com confirmacao, fazer agora). **Ciclo E (feito)**: reconstrucao aprovada do lock a partir da evidencia (`lockRebuildPlan`/`applyLockRebuild`: so acrescenta, so com pasta no deposito, selecao por entrada, hash confere/mudou, `safeEdit` com backup, `create` sem sobrescrever, revalidado na aplicacao; lock invalido nao se reconstroi - restaura-se backup verificado); banner + diff na UI. YAML: aspas escapadas/dobradas e comentario depois das aspas deixam de ser falso positivo. **Falta**: cache de hash por (path, tamanho, mtime), converter `copy`<->`symlink` (D), `choose` com binario confiavel sem versao (decisao: seguir estrito).

##  OBRIGATORIO no proximo major (1.0): gerenciar outra maquina via SSH
**Decisao do usuario (17/10): sem isto nao ha 1.0.** O app no Mac gerencia as skills de uma maquina remota (Linux, servidor,
container) pela SSH, com as mesmas garantias que tem localmente. O gerenciamento e o mesmo; muda so onde roda.
O que falta (conferido em 17/10):
- **Nucleo no Linux**: o `Package.swift` declara so macOS; `CryptoKit` em `Backup`, `BackupManifest` e `GitTree` (exclusivo da
  Apple; trocar por `swift-crypto` ou SHA proprio, decisao a tomar: hoje o projeto nao tem nenhuma dependencia); `import SQLite3`
  e modulo do Darwin (no Linux precisa de alvo `systemLibrary`); `trashDirectory` em `ToolRemoval`. Binario estatico com o
  Swift Static Linux SDK (musl) para rodar ate no Alpine. Os testes rodam num container Linux.
- **`skillctl` que escreve**: hoje so le (`doctor`, `plan`, `outdated`) e faz backup do estado. Precisa de expor, consertar,
  remover, desfazer, desligar na config e instalar via `skills`, no mesmo fluxo plano -> aprovacao -> aplicacao revalidada.
- **Transporte**: o app roda o `skillctl` remoto pela SSH do usuario (chaves e `~/.ssh/config` dele; o app nao guarda segredo),
  recebe o plano em JSON, mostra, e a aprovacao fica presa ao plano exato que o usuario viu (como `acceptLockBaseline`).
- **Testes**: um container com ferramentas e o `skills` reais (o que montamos em 17/10, `scripts/linux-home/`) vira teste.

## Proximos
| # | Entrega | Fecha quando |
|---|---|---|
| UI-B | Telas: catalogo (quais ferramentas veem cada skill, restricao `skill_compat`), candidatos para aprovar/revogar, projetos, `incompatibleExposures` com acao "remover link" (com backup) | o caso ".clawness so Claude" aparece como alerta acionavel |
| C | **Backup verificavel**: manifesto (hash local, tipo, permissoes, destino dos links), detectar backup incompleto, restauracao em ambiente isolado, retomar operacao interrompida; cache de hash por (path, tamanho, mtime) | recuperar com lock ausente |
| D | **Restauracao controlada + reparo de links**: candidata = copia com `verified=1` (tree SHA == lock) ou backup; staging privado; nunca sobrescrever reinstalacao concorrente; preservar links ambiguos; tudo no `recovery_history`; converter `copy`<->`symlink` | nenhuma sobrescrita concorrente |
| E | **Reconstrucao aprovada do lock** + integracao com `npx skills` (versao conhecida, backup previo, verificacao posterior) | usuario aprova o diff antes de gravar |

Depois: editor de SKILL.md e de configs (so campos conhecidos, ver "NUNCA editar" em `docs/research.md`), skills protegidas (superpowers, ponytail, surgical-patch, i-have-adhd, coderabbit-review, systematic-debugging, external-model-audit-coordinator), bomxruim, orcamento de contexto, graficos, tela de log, botao Atualizar, convencoes configuraveis, busca com slider de fuzziness, tema por ferramenta.

### Instalacao por escopo e por ferramenta (requisito do usuario)
- Padrao: **global + symlink**. Projeto separado do global, com symlink **ou copia real**. Projetos so entram por aprovacao explicita (`approved_root`); o app nunca varre o HOME.
- Skills restritas a algumas ferramentas (ex.: `.clawness`, so Claude): `skill_compat` por (pasta, tipo); `incompatibleExposures()` aponta toda ferramenta que a enxerga fora da lista - inclusive as 23 "universais" que leem `~/.agents/skills` direto.
