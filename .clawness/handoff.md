# Handoff — SkillManager (2026-10-14 15:30)

Tudo commitado em main; 137 testes passam. Detalhe: docs/REPORT-2026-10-14.md seção 4 (atualizações até 15h) e docs/STATUS.md (itens 8-11).

**Feito hoje:** P-1..P-13, revisão externa 6, P-11 (aba Atualizações + `skillctl outdated`), STATUS 8 (regras de lint), 9 (cópia→atalho),
10 (ações por projeto), correções da aba Atualizações relatadas pelo usuário.

**Tela sem kimi-cu:** `osascript .scratch/<x>.applescript` funciona (System Events: abrir ⇧⌘C, clicar aba por `description` em
`radio buttons of tab group 1 of group 1 of window`). NÃO usar `entire contents` (trava com 668 linhas). Não automatizar com o
usuário digitando no Terminal (rouba o foco).

**Próxima ação (com o usuário):** P-12 restante — Aplicar da grade, restaurar config, desligar no Codex reiniciando o Codex, plugins,
atualizar de verdade (aba Atualizações), trocar cópias por atalho (560 exposições `copy`) — tudo muda a config/disco real.

**Limites conhecidos:** desatualizadas só para fonte GitHub com tree SHA (projeto/clone/outras fontes ficam "fora da verificação");
origem por marketplace de cada ferramenta não é identificada (só "pasta própria de X"); atalho→cópia não existe (invariante 2).

**Autostart:** no
