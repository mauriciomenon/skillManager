# Handoff — SkillManager (2026-10-12 22:05)

Estado completo: `docs/STATUS.md` (feito / parcial / falta), `ROADMAP.md`, `docs/research.md`. Código em `main`, tudo commitado (82 testes). App: `scripts/package_app.sh` → `build/SkillManager.app`.

**O usuário está insatisfeito com**: texto cortado em linha selecionada, contraste na seleção, e features pedidas que faltam. Mudanças recentes (`Tinted`, `SidebarRowView`, colunas mais largas, agrupamento de cópias) NÃO foram vistas com a janela ativa — conferir abrindo o app e clicando de verdade.

**Próxima ação (uma)**: abrir o app, selecionar uma skill e uma ferramenta na lateral com a janela em foco e corrigir qualquer texto cortado/ilegível em `Sources/SkillManagerApp/Views.swift` (tabela, `SidebarRowView`), `Filters.swift`, `ToolPage.swift`.

**Pedidos do usuário ainda sem entrega** (prioridade dele): (1) ler o SKILL.md e corrigir avisos pelo app (editar description); (2) ligar uma skill a uma ferramenta pela tela (`LinkOps.planExpose` já existe, sem UI); (3) tirar skill "local" e arrumar a configuração da ferramenta (hoje o app não edita configs); (4) visão por projeto; (5) escolher colunas, agrupar, salvar visões; (6) busca no corpo do SKILL.md.

**Fatos que custaram caro**: `skills remove -a <tool>` apaga a pasta global e o lock (nunca usar); universal = ferramenta que lê `~/.agents/skills` direto, sem atalho por skill; texto de UI sem jargão ("pasta global", "atalho", "desinstalar"; nada de "depósito"/"candidatas"); sem heredoc nem `sed` com `\`; em `#expect` não usar `await`/`try` dentro de `&&`; revisores externos (Codex/Cursor) criam `AGENTS.md` — conferir `git status`.

**Aviso ao próximo modelo**: o modelo anterior abandonou o plano por volta das 20:57 (depois do ciclo E) e andou em círculos de revisão/hardening e "pronto" sem ver a janela ativa; leia "Retrospectiva honesta" em `docs/STATUS.md` e NÃO termine turnos com "qual vem agora?": execute a lista do usuário na ordem.

Uncommitted: nada. Open questions: nenhuma bloqueante.

**Autostart:** no
