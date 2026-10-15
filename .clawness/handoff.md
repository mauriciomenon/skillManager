# Handoff — SkillManager (2026-10-15 08:20)

Main commitado (168 testes), tag local `v0.2.0`. App instalado em /Applications/SkillManager.app (0.2.0, assinatura ok, 0% CPU parado).
Zip: build/SkillManager-0.2.0.zip; notas: .scratch/release-notes-0.2.0.md (seção 0.2.0 do CHANGELOG). Revisão 10: REPORT "Revisão 10".

**Bloqueado (precisa do usuário):** criar o remoto no GitHub foi negado pelo classificador ("Remote Repoint"). Para publicar:
  gh repo create mauriciomenon/skillManager --private --source . --remote origin --push
  git push origin v0.2.0
  gh release create v0.2.0 build/SkillManager-0.2.0.zip --title "SkillManager 0.2.0" --notes-file .scratch/release-notes-0.2.0.md

**Visto na tela:** grade 3 estados + seleção/lote; estado sem cor (bolinha pastel); lixo do app; Atualizações; clique direito
"Exportar prompt para IA" (menu visto; submenu/prompt não clicados).
**Só compilado/testado:** config por projeto (sem projeto aprovado), arquivo da skill, verificação pós-update, ⌘/⇧ na grade.

**Abertos (decisão do usuário):** barra lateral colorida (só com desenho aprovado); pasta de ferramenta que aponta para a de outra
(remover de uma remove das duas); omp sem cota; regra de testes no ~/.claude/CLAUDE.md (guard bloqueia).
**Não aplicado na máquina do usuário:** grade, cópia→atalho, update das 3 desatualizadas (usuário disse não fazer).

**Tela:** `python3 -I .scratch/kcu.py batch '[[tool,{args}],...]' 'filtro'` ($SHOT/$SNAP); "user_intervened" = parar.

**Autostart:** no
