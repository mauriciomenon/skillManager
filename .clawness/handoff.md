# Handoff — SkillManager (2026-10-14 19:35)

Main commitado (151 testes); app em build/SkillManager.app. Revisão 8 (Codex/Cursor/Devin) aplicada: editores de config
respeitam strings multilinha (TOML/YAML/Codex), chave com escape, atalho para fora do projeto, regra do opencode.

**Próximo (nesta ordem):**
1. Revisão externa 9 curta só dos editores (`git diff 09ddf43..HEAD -- Sources/SkillCore`), Codex com `< /dev/null`.
2. Config por PROJETO na tela: núcleo pronto (`setJSONOff(project:)`, `jsonRefs(projects:)`, `jsonOffCause(project:)`);
   falta célula/estado por (ferramenta, projeto), `applyConfigOff(project:)` e desfazer por projeto. pi de projeto fora.
3. Copilot `ignoredSkillsLocations` (por pasta), OpenCode `opencode.jsonc`, Crush `.crush.json`.

**Não verificado na tela:** ⌘/⇧ na grade (clique automático não manda modificador).
**Não aplicado na máquina do usuário** (só quando ele pedir): grade, cópia→atalho (519), update das 3 desatualizadas.

**Tela:** `python3 -I .scratch/kcu.py batch '[[tool,{args}],...]' 'filtro'` ($SHOT/$SNAP); "user_intervened" = parar.
**Pendente do usuário:** regra de testes no ~/.claude/CLAUDE.md (guard bloqueia escrita fora do repo).

**Autostart:** no
