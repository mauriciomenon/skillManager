# Handoff — SkillManager (2026-10-14 09:20)

Tudo commitado em main (c6f1c9a..62ec72f, 10 commits). Duas interfaces: clássica (só compatibilidade) e NOVA (⇧⌘C; trabalhar nela). STATUS itens 12–19; prompt completo em docs/next-agent-prompt.md.
Revisão 4 aplicada: Cursor (62ec72f), segurança automática (6f55a72, 0f9fa59), Codex P1 (último commit).

**Próxima ação**: corrigir os P2 do Codex (fim de .scratch/rev4-codex.txt): dono fixo da folha aberta (ModelSheets), confirmação de restaurar lock só na janela ativa (History.swift:46), avisos da aba Skills recarregar após rescan, recarregar plugins após restaurar config, cachear rows da aba Skills. Depois testar as folhas na janela nova com o usuário.

Pendentes menores conhecidos: ConfigRestoreSheet fecha antes do fim (erro só na barra); NewToolsTab recalcula linhas a cada desenho da aba; Plugins abre como aba e como folha na interface nova.

Perguntas em aberto: desatualizadas (prompt item 6)? semente v9?

**Autostart:** no
