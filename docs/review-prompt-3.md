# Revisão 3 (2026-10-13): mudanças não commitadas

Você é revisor. SOMENTE LEITURA: não edite, não crie arquivos, não rode comandos que escrevam. Leia `CLAUDE.md` (invariantes) e o diff em `.scratch/rev3.diff` (arquivos novos: `Sources/SkillCore/ToolGrid.swift`, `GridExport.swift`, `Sources/SkillManagerApp/GridWindow.swift`, `GridApply.swift`, `PluginsSheet.swift`).

O que mudou: desligar skill por config no Claude (`skillOverrides`) e no Codex (`[[skills.config]] enabled=false`, `ToolConfig.setCodexOff`), plugins do Claude (`enabledPlugins`), estado `CatalogItem.configOff`/`activeHarnesses`, grade global skill × ferramenta (`ToolGrid.plan` + `GridWindow` + `Model.applyGrid`), exportação (`GridExport`), proteção, `tool_exclusion` só depois do rescan, `refreshActions` sem `try?`.

Procure, em ordem: (1) perda/corrupção de config de terceiros (TOML/JSON editados por linha; verificações que deixam passar algo errado; corrida entre duas edições do mesmo arquivo); (2) estado inconsistente entre telas (grade × lista × painel × desfazer); (3) erros engolidos (`try?`, `catch` vazio, erro virando "vazio"); (4) desempenho da grade (669 skills × 70 ferramentas); (5) segurança (injeção em TOML/JSON/CSV/XML, caminhos).

Responda em português, NO MÁXIMO 60 linhas: lista numerada por gravidade, cada item com arquivo:linha, o defeito, o cenário concreto que quebra, e a correção em uma linha. Não liste estilo. Se não achar nada grave numa categoria, não escreva sobre ela.
