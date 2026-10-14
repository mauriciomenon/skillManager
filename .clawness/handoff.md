# Handoff — SkillManager (2026-10-14 18:50)

Main commitado; app empacotado em build/SkillManager.app. Config por ferramenta em `docs/tool-skill-configs.md`.

**Feito hoje (visto na tela via kimi-cu):** grade 3 estados + seleção múltipla (clique no nome da skill/ferramenta, ⌘/⇧,
clique direito e barra de lote; botão "Grade" no topo da interface nova); bolinha pastel de estado na aba Skills; lixo do app com
diário + "Devolver" (aba Recuperação); desligar na config de Claude, Codex, Gemini, Qwen, droid, Copilot CLI, Crush, opencode,
Kilo, Hermes, omp, Vibe, pi (edição textual mínima: só a linha da skill muda).

**Próximo:** revisão externa 8 (Codex/Cursor/Devin, `docs/review-prompt-7.md` como base) sobre `git diff 236fd88..HEAD`;
depois OpenClaw (JSON5), Copilot `ignoredSkillsLocations`, arquivos de projeto (`.vibe/`, `.omp/`, `.pi/`, `.kilo/`).

**Não verificado:** ⌘/⇧ na grade (clique automático não manda modificador); aplicar de verdade na máquina do usuário (grade,
cópia→atalho 519, update das 3 desatualizadas) — só quando ele pedir.

**Tela:** `python3 -I .scratch/kcu.py batch '[[tool,{args}],...]' 'filtro|da|arvore'` ($SHOT/$SNAP). Se "user_intervened": parar.

**Pendente do usuário:** regra de testes no ~/.claude/CLAUDE.md (guard bloqueia escrita fora do repo).

**Autostart:** no
