# Revisão 6 (2026-10-14): correções P-1..P-10 da rodada 5

Você é revisor. SOMENTE LEITURA: não edite, não crie arquivos (nem AGENTS.md), não rode comandos que escrevam. Leia `CLAUDE.md` (invariantes), `docs/REPORT-2026-10-14.md` (seção 4: pendências P-1..P-12 e o que cada commit fez) e o diff completo em `.scratch/rev6.diff` (commits desde b637588: Codex desligado por cópia real, religar Claude pela causa, navegação da interface nova, detalhe após rescan, aviso da grade, pasta ilegível, SafeOpen, grade sem corte, `Backup.createNew`, restauração tudo-ou-nada, folha presa à janela dona, cache da aba Skills, leitura numerada do catálogo `stampedCatalog`/`publish`, aviso Editor × folha SKILL.md).

Objetivo: achar o que estas correções QUEBRARAM ou deixaram pela metade. Confira o código atual antes de apontar. Procure, em ordem:
1. perda ou corrupção de arquivo de terceiros (settings.json, config.toml, SKILL.md, lock) ou violação das invariantes do CLAUDE.md (ex.: `renamex_np`, desfazer da restauração);
2. estado inconsistente: `publish` descartando leitura que deveria valer, `activeUI` preso depois de fechar folha, `editorDraftKey` velho, cache da aba Skills sem invalidar;
3. erro engolido (`try?`, catch vazio, erro virando "vazio");
4. travamento/lentidão na main thread;
5. segurança (injeção em TOML/JSON, abrir/executar arquivo de terceiros, caminhos).

Responda em português, NO MÁXIMO 50 linhas: lista numerada por gravidade (P1 = perde dado/segurança, P2 = estado errado, P3 = menor), cada item com arquivo:linha, o defeito, o cenário concreto que quebra e a correção em uma linha. Termine com uma linha "Veredito:" (pronto / pronto com ressalvas / não pronto) e o porquê.
