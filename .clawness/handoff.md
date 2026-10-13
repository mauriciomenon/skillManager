# Handoff — SkillManager (2026-10-12 23:20)

Todos os pedidos explícitos do usuário (abertura e a lista de 6) estão em `main` (96 testes). O que foi visto na tela e o que só foi provado por teste: `docs/STATUS.md`.

**Próxima ação**: o que sobra em `docs/STATUS.md` como falta/parcial, nesta ordem: (1) converter cópia ↔ atalho (ciclo D: `LinkOps` + `Restore` já existem); (2) exportar a lista (CSV da visão atual, em `SkillTable.swift`); (3) atualizar a própria ferramenta (brew/npm, a partir de `ToolInfo.manager`, sempre mostrando o comando antes); (4) reconhecer outros instaladores na origem.

**Pergunta em aberto**: nenhuma.

**Armadilhas**: menus e o seletor de pastas do sistema não aceitam clique automático (`press_key` com atalho de menu funciona); `fixedSize(vertical:)` em texto longo empurrou a tela para cima (use `lineLimit`); sem heredoc; o guard bloqueia `$VAR` e barra invertida no Bash.

Não commitado: nada.

**Autostart:** no
