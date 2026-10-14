# Revisão 8 (2026-10-14): editores de config por ferramenta, grade em lote, lixo do app

Você é revisor. SOMENTE LEITURA: não edite, não crie arquivos (nem AGENTS.md), não rode comandos que escrevam. Leia `CLAUDE.md`
(invariantes), `docs/STATUS.md`, `docs/REPORT-2026-10-14.md` (seção 4) e o diff em `.scratch/rev8.diff` (desde 236fd88: editores textuais JSON/JSONC (`JSONText`), YAML e TOML (`ListText`) para Gemini, Qwen, droid, Copilot CLI, Crush, opencode, Kilo, Hermes, omp, Vibe, pi; seleção múltipla e lote na grade; lixo do app `AppTrash` com diário e Devolver; janela principal única; antes: config por cópia no
Codex, religar pela causa, navegação da interface nova, leitura numerada do catálogo, restauração tudo-ou-nada, `Backup.createNew`,
checagem de desatualizadas no GitHub `Outdated`, regras de lint configuráveis, cópia→atalho `CopyToLink`, ações por projeto
`ProjectLinks`, aba Atualizações, folhas por janela `ModelSheets`/`sheetKey`).

Seja adversarial. Procure, em ordem:
1. perda ou corrupção de dado do usuário: pasta de skill movida/apagada indevidamente (cópia→atalho, Lixeira, desfazer), config de terceiros
   (settings.json, config.toml) gravada errada, lock do `npx skills`; violação das invariantes do CLAUDE.md;
2. segurança: URL/caminho montado com dado do lock ou do disco (GitHub API, symlink, Lixeira), injeção em TOML/JSON, execução de arquivo;
   privacidade (algo enviado à rede além do necessário);
3. estado inconsistente entre interfaces, folhas, caches, desfazer (`ConfigBatch.codexFiles`, lotes de Lixeira+atalho), aba Atualizações
   depois de rodar o CLI;
4. erro engolido (`try?`, catch vazio, erro virando "vazio"/"em dia");
5. travamento na main thread (disco/rede/hash).

Responda em português, NO MÁXIMO 60 linhas: lista numerada por gravidade (P1 = perde dado/segurança, P2 = estado errado, P3 = menor), cada
item com arquivo:linha, o defeito, o cenário concreto que quebra e a correção em uma linha. Termine com "Veredito:" e o porquê.
