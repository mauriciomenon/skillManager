# Handoff — SkillManager (2026-10-14 23:30)

Main commitado (165 testes). README.md e CHANGELOG.md (0.2.0) criados. Revisão 10 (app inteiro; Codex, Cursor, Devin,
opencode/muse, pi/glm, Grok, Hermes, omp) feita: 14 achados corrigidos (`b3c0b9a`, `52d7e30`), recusados e abertos com
motivo em `docs/REPORT-2026-10-14.md`, seção "Revisão 10". Release/tag/push: outra etapa (não feito aqui).

**Próximo (nesta ordem):**
1. Ver na tela com o usuário (P-12): Aplicar da grade, Devolver, aba Atualizações rodando um update de verdade, config por projeto.
2. Abertos da revisão 10: pasta de ferramenta que é atalho para a de outra (decisão: recusar quebra Codex × codex-home);
   raiz quebrada some do inventário; editor lê SKILL.md na main thread.
3. `scripts/package_app.sh` ainda grava `CFBundleShortVersionString` 0.1.0 (o CHANGELOG diz 0.2.0): a etapa de release decide.

**Não aplicado na máquina do usuário** (só quando ele pedir): grade, cópia→atalho, update das 3 desatualizadas.

**Revisores:** cota do opencode-go esgotada → usar `openrouter/...` (docs/external-models.md).
**Tela:** `python3 -I .scratch/kcu.py batch '[[tool,{args}],...]' 'filtro'`; "user_intervened" = parar.

**Autostart:** no
