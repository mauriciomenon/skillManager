# Revisão 5 (2026-10-14): validação final de tudo desde f8a99a8

Você é revisor. SOMENTE LEITURA: não edite, não crie arquivos (nem AGENTS.md), não rode comandos que escrevam. Leia `CLAUDE.md` (invariantes), `docs/STATUS.md` (itens 12–19) e o diff completo em `.scratch/rev5.diff` (13 commits: config por ferramenta no Claude/Codex, plugins, grade, exportação, guias de problema, orçamento, restauração de config, editor do SKILL.md, caches de desempenho, Model dividido, duas interfaces com folhas compartilhadas `ModelSheets`, abertura segura `SafeOpen`, correções das revisões 3 e 4).

Objetivo: achar o que AINDA está errado depois das revisões 3 e 4. Não repita achados já corrigidos (confira o código atual antes). Procure, em ordem:
1. perda ou corrupção de arquivo de terceiros (settings.json, config.toml, SKILL.md, lock) ou violação das invariantes do CLAUDE.md;
2. estado inconsistente entre as duas interfaces, os caches (`visible`, `count`, `tools`, `itemsVersion`) e o desfazer (`ConfigBatch`);
3. erro engolido (`try?`, catch vazio, erro virando "vazio");
4. travamento/lentidão na main thread;
5. segurança (injeção em TOML/JSON/CSV/XML, abrir/executar arquivo de terceiros, caminhos).

Responda em português, NO MÁXIMO 50 linhas: lista numerada por gravidade (P1 = perde dado/segurança, P2 = estado errado, P3 = menor), cada item com arquivo:linha, o defeito, o cenário concreto que quebra e a correção em uma linha. Termine com uma linha "Veredito:" (pronto / pronto com ressalvas / não pronto) e o porquê.
