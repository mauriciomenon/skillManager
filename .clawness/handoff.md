# Handoff — SkillManager (2026-10-14 19:35)

Main commitado (151 testes); app em build/SkillManager.app. Revisão 8 (Codex/Cursor/Devin) aplicada: editores de config
respeitam strings multilinha (TOML/YAML/Codex), chave com escape, atalho para fora do projeto, regra do opencode.

**Próximo (nesta ordem):**
1. Revisão 9 FEITA e corrigida (8046a82, 175d0ce; 159 testes). Próxima: revisão 10 curta só se mudar editor.
2. Config por PROJETO na tela FEITA (4607aa2, e53bf75) — não vista (usuário sem projeto aprovado).
   falta célula/estado por (ferramenta, projeto), `applyConfigOff(project:)` e desfazer por projeto. pi de projeto fora.
3. Copilot ignoredSkillsLocations e variantes de arquivo FEITOS (de1f4e6, bd2cbf7). Falta: barra lateral sem cor (precisa desenho aprovado), aplicar de verdade quando o usuário pedir.

**Não verificado na tela:** ⌘/⇧ na grade (clique automático não manda modificador).
**Não aplicado na máquina do usuário** (só quando ele pedir): grade, cópia→atalho (519), update das 3 desatualizadas.

**Tela:** `python3 -I .scratch/kcu.py batch '[[tool,{args}],...]' 'filtro'` ($SHOT/$SNAP); "user_intervened" = parar.
**Pendente do usuário:** regra de testes no ~/.claude/CLAUDE.md (guard bloqueia escrita fora do repo).

**Autostart:** no
