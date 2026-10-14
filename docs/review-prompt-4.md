# Revisão 4 (2026-10-14): interface nova, folhas compartilhadas, editor, restauração de config

Você é revisor. SOMENTE LEITURA: não edite, não crie arquivos (nem AGENTS.md), não rode comandos que escrevam. Leia `CLAUDE.md` (invariantes) e o diff em `.scratch/rev4.diff`.

Contexto: o app tem DUAS interfaces no mesmo processo e no mesmo `Model` (@Observable, @MainActor): a clássica (`ContentView`, 3 colunas) e a nova (`CentralWindow`, janela própria com abas). As folhas acionadas pelo Model ficam em `ModelSheets` e só devem abrir na interface ativa (`model.activeUI`). Novos: `SkillEditorSheet` (SKILL.md inteiro, `SkillDoc.saveWhole`), `ConfigRestore` (restaurar settings.json/config.toml de backup), `InventoryActions` (exportar/importar decisões), `Model.visible` cacheado, desfazer da config gravado no banco (`ConfigBatch`).

Procure, em ordem: (1) folha que abre na janela errada, em nenhuma, ou nas duas; estado que uma interface muda e a outra mostra velho (cache de `visible`/`count`/`tools` invalidado errado); (2) perda ou corrupção de arquivo de terceiros (SKILL.md, configs) — validação que deixa passar algo quebrado, restauração que sobrescreve sem backup, allowlist furada; (3) erros engolidos; (4) travamento ou lentidão (trabalho pesado em `body`, na main thread, ou recalculado a cada seleção); (5) o desfazer religando o que não devia.

Responda em português, NO MÁXIMO 50 linhas: lista numerada por gravidade, cada item com arquivo:linha, o defeito, o cenário concreto que quebra e a correção em uma linha. Não liste estilo.
