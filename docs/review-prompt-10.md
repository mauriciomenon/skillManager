# Revisão 10 (2026-10-14): o app inteiro, antes do primeiro uso real

Você é revisor. SOMENTE LEITURA: não edite, não crie arquivos (nem AGENTS.md), não rode comandos que escrevam. Leia `CLAUDE.md`
(invariantes) e revise TODO o código em `Sources/` (`SkillCore` = lógica; `SkillManagerApp` = UI SwiftUI; `skillctl` = CLI).
O usuário vai começar a usar o app amanhã na máquina dele: o que importa é não perder nada nem gravar errado.

Pontos de maior risco: `ToolConfig.swift`/`ToolConfigJSON.swift`/`JSONText.swift`/`ListText.swift` (editores de config de 15
ferramentas: JSON/JSONC/YAML/TOML), `Backup.swift` (`safeEdit`, `createNew`), `AppTrash.swift` (lixo do app + Devolver),
`CopyToLink.swift`, `LinkOps.swift`, `Restore.swift`, `ConfigRestore.swift`, `LockFile.swift`, `SkillsCLI.swift`, `Outdated.swift`,
`ProjectLinks.swift`, `Database.swift`/`Store.swift`, e na UI `GridApply.swift`, `ModelConfig.swift`, `ModelActions.swift`.

Seja adversarial. Procure, em ordem:
1. perda ou corrupção de dado: pasta de skill movida/apagada indevidamente, config de terceiros gravada errada (estrutura, escape,
   comentário, string multilinha, arquivo que mudou entre ler e gravar), lock do `npx skills`; violação das invariantes do CLAUDE.md;
2. segurança: caminho/URL montado com dado do lock ou do disco, symlink que escapa, injeção em TOML/JSON/YAML, argumento de CLI,
   execução de arquivo; algo enviado à rede além do necessário;
3. estado errado: o app diz que fez e não fez (ou o contrário), desfazer que volta coisa a mais/a menos, caches e interfaces divergentes;
4. erro engolido (`try?`, catch vazio, erro virando "vazio"/"em dia"/"sucesso");
5. travamento na main thread (disco, rede, hash, processo).

Responda em português, NO MÁXIMO 60 linhas: lista numerada por gravidade (P1 = perde dado/segurança, P2 = estado errado,
P3 = menor), cada item com arquivo:linha, o defeito, o cenário concreto que quebra e a correção em uma linha. Não repita
achados que o código já trata (confira antes). Termine com "Veredito:" (pronto / pronto com ressalvas / não pronto) e o porquê.
