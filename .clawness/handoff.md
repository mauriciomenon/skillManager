# Handoff — SkillManager (2026-10-14 16:15)

Main commitado. Hoje: grade em 3 estados (ligada → desligada na config → removida), lixo do app com diário
(`AppTrash`, Application Support/SkillManager/trash/journal.jsonl), revisão externa 7 (Codex/Cursor/Devin) aplicada em 10 commits,
pesquisa de config por ferramenta em `docs/tool-skill-configs.md`.

**Feito e visto na tela:** desligar por config em Gemini, Qwen, droid, Copilot CLI, Crush, opencode (`ToolConfigJSON.swift`; grade
aceita "desligar" no crush). Limite: reescreve o JSON com chaves ordenadas (perde a ordem/formatação do usuário; backup ISO antes) —
próximo passo: edição que preserva o texto do arquivo e só mexe no campo da skill.

**Tela:** `python3 -I .scratch/kcu.py batch '[["get_window_state",{...}],["click",{... "screenshot_id":"$SHOT","x":..,"y":..}]]'`
(kimi-cu por MCP, sem roubar o foco). Visto hoje: grade 3 estados, aba Atualizações, Saúde (regras + 519 cópias idênticas).

**Próximo:** YAML/TOML/JSONC (Hermes, Vibe, Kilo, OpenClaw, omp); Aplicar real da grade, cópia→atalho e update do CLI na máquina
do usuário (ele pediu para fazer, não deixar para ele) — com backup e desfazer, conferindo na tela.

**Pendente do usuário:** regra de testes no ~/.claude/CLAUDE.md bloqueada pelo guard de projeto (texto no último relato).

**Autostart:** no
