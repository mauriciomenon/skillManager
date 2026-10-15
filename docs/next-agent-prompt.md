# Prompt para o próximo agente (copiar e colar inteiro)

Você vai continuar o SkillManager, app macOS (SwiftUI + SwiftPM) em a pasta do repositório, branch `main`. Trabalhe em português com o usuário. Não pare pela metade: termine cada item com teste e verificação na tela antes de passar ao próximo, e não termine o turno perguntando "qual vem agora?". A lista abaixo já é a ordem.

## Antes de tudo (5 min)
1. Leia `CLAUDE.md` (invariantes: escrita em arquivo de terceiros só via `Backup.safeEdit`; nunca `try?` em inventário ou escrita no banco; erro nunca vira "vazio"; delegar ao CLI `skills`, nunca ser dono do conteúdo).
2. Leia `docs/STATUS.md`, seção "Auditoria" (itens 1–14), e `.clawness/memory.md` se existir no disco (armadilhas reais; local, não versionado).
3. `git status`: há cerca de 34 arquivos **não commitados** (fases 1–3, grade, plugins, Codex, painel de problemas, revisão 3). Rode `swift build 2>&1 | grep -E "error:|Build"` e `swift test 2>&1 | grep -E "issue|Test run" | tail -2` (esperado: 112 testes passando). **Commit só quando o usuário aprovar.** Mensagem por tema, com `git commit -m "título" -m "corpo"` (sem heredoc).

## Regras do usuário (custaram caro)
- Layout final = 3 colunas verticais (lateral · lista · painel). **Nunca mexer na barra lateral esquerda.** Mudança de layout (inclusive botão novo na barra de ferramentas) só depois de mostrar um desenho (AskUserQuestion com preview) e ter aprovação.
- O app **nunca pode travar nem ficar lento**. Meça: `footprint <pid>` (memória real) e `sample <pid> 10 -file .scratch/x.sample` enquanto usa a tela (setas com `press_key`). Lições: nada de `selectedItems`/`visible` dentro de `contextMenu` da barra; `LazyVStack` só é lazy em `ScrollView` de 1 eixo; nada de um botão com `.help` por célula.
- Ver na tela com a janela ativa antes de dizer "pronto" (`bash scripts/package_app.sh && open build/SkillManager.app`; atalhos de menu via `press_key`, ex. ⇧⌘T abre a grade). Se o clique automático avisar "user intervened", pare de controlar a tela.
- Não aplicar na config REAL do usuário (settings.json, config.toml) só para testar: prove por teste ou peça.
- Shell: o guard bloqueia `$VAR`, `$(...)`, barra invertida em comandos, heredoc e redirecionamento fora do projeto. Use Edit/Write para código; arquivos temporários em `.scratch/` (ignorado pelo git).
- Revisores externos: `docs/external-models.md` (Cursor `--mode ask` e Codex astra xhigh foram os melhores). Prompt de revisão pronto: `docs/review-prompt-3.md` (refaça o diff em `.scratch/rev3.diff` com `git add -N Sources Tests && git diff > .scratch/rev3.diff`). Confira cada achado no código antes de aplicar. Depois, `git status` para apagar arquivos que eles criarem.

## Pendências, nesta ordem
1. **Verificar na tela o que só foi provado por teste**: tela de plugins do Claude (menu Skills → "Plugins do Claude…"), favoritas e exportar da grade (popover e janela de salvar), correção de nomes em lote no painel "Problemas por tipo" (use uma skill de teste, não as do usuário), Aplicar da grade com uma célula de atalho numa skill de teste. Desligar no Codex reiniciando o Codex: peça ao usuário.
2–4. FEITOS (STATUS item 15): caches de lista/contagens/caminho, `Model.swift` dividido, desfazer da config gravado no banco.
Ver docs/REPORT-2026-10-14.md (pendências P-1..P-12). 5, 7, 8. FEITOS por teste (STATUS item 16), **falta ver na tela**: menu Skills (exportar lista, exportar/importar decisões), Backups → configs → "Restaurar…" (abra e cancele), limite de tokens na página da ferramenta, cartões "Acima do orçamento" e "Mesmo nome, conteúdo diferente". Falta ainda: comparação lado a lado das cópias divergentes.
6. **Desatualizadas: BLOQUEADO por decisão do usuário.** O CLI `skills` 1.7.2 (/opt/homebrew/bin/skills) não tem comando de checagem (só add/remove/list/find/update/use/init/experimental_*). Opções a apresentar: (a) não fazer; (b) o app compara `skillFolderHash` do lock com o hash da pasta no GitHub (rede, limite de 60 req/h sem login); (c) esperar o CLI ganhar o comando.
9. **Página de saúde global**: os cartões de "Problemas por tipo" + links quebrados + órfãs da config + "voltaram depois de tiradas" + orçamento, cada um com a ação. Se precisar de entrada nova na barra lateral, desenho e aprovação ANTES.
10. **STATUS itens 6, 8, 9, 10**: editar o SKILL.md inteiro no app; convenções de nome e tamanho configuráveis; converter cópia ↔ atalho; ações por projeto.
11. **Item 11 (instalar/atualizar pela tela de verdade)**: só com o usuário presente.
12. Menor: a migração v9 semeia `skill_protected` com nomes pessoais; pergunte ao usuário se fica (é o app dele).

Ao fim de cada item: marcar em `docs/STATUS.md`, lição nova (se houver) numa linha em `.clawness/memory.md` (local), e atualizar `.clawness/handoff.md` (curto: próxima ação, não commitado, perguntas em aberto).
