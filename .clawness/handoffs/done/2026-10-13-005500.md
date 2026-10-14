# Handoff — SkillManager (2026-10-13 00:55)

Em `main`, tudo commitado, 105 testes. Estado e pendências: `docs/STATUS.md`, seção "Auditoria" (itens 1–11; 3 e 4 feitos).

**Próxima ação**: item 1 da Auditoria, "desligar só no Codex". Em `Sources/SkillCore/ToolConfig.swift`, acrescentar `setCodexOff(paths:off:home:backup:)`, espelho de `setClaudeOff`: off acrescenta `[[skills.config]]\nenabled = false\npath = "<dir>/SKILL.md"`, on remove com `removeCodexRefs`. Teste em `ToolConfigTests`. Botão no painel (`Views.swift`, perto de "Desligar só no Claude"), na seleção (`Filters.swift` BulkDetail) e no menu da ferramenta codex (`toolMenu`). Depois os itens 2, 5 e 6.

**Regras do usuário (custaram caro)**: layout FINAL = 3 colunas verticais (lateral · lista · painel); painel embaixo foi tentado e removido, não reabrir. NUNCA mexer na barra lateral esquerda. Mudança de layout só depois de mostrar um desenho (AskUserQuestion com preview) e ter aprovação. Ver a tela com a janela ativa antes de dizer "pronto". Não terminar o turno com "qual vem agora?".

**Armadilhas**: o guard bloqueia `$VAR`, `$(...)`, barra invertida e `sed -i` com texto longo (use Edit); sem heredoc; menus do sistema não aceitam clique automático (use atalho com `press_key`); o `tab` manda o foco para a busca.

Não commitado: nada. Perguntas em aberto: nenhuma.

**Autostart:** no
