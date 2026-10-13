# Handoff — SkillManager (2026-10-12 22:35)

Feito nesta sessão (em `main`, 88 testes): chips legíveis na linha selecionada, ler e corrigir o SKILL.md (`SkillDocSheet`), ligar/desligar por ferramenta (`ToolLinksSheet`) e visão por projeto (seção Projetos). Detalhes, e o que só foi provado por teste: `docs/STATUS.md`.

**Próxima ação**: item 5 do STATUS.md (escolher colunas, agrupar, salvar visões). No `Table` de `SkillList` em `Sources/SkillManagerApp/Views.swift`: usar `TableColumnCustomization` + `@SceneStorage` para colunas visíveis e ordem. Depois o item 6 (busca no corpo do SKILL.md).

**Pergunta em aberto (bloqueia o item 3)**: o que é "tirar skill local e arrumar a configuração da ferramenta"? Qual ferramenta, qual arquivo de config e o que está errado nele hoje? Sem essa resposta, não escrever em config de terceiros.

**Armadilhas**: o seletor de pastas do sistema (NSOpenPanel) não aceita clique nem tecla automáticos; o Cancelar funciona por `index` AX. A tabela só fica azul depois de `press_key tab`, porque o clique em segundo plano não dá foco a ela. O guard bloqueia escrita fora do repo: skill de teste vai em `.claude/skills/` (ignorado pelo git). Sem heredoc.

Não commitado: nada.

**Autostart:** no
