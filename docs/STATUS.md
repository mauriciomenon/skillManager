# Estado da implementação (2026-10-12, 21:50)

Legenda: **feito** = existe, testado e visto no app · **parcial** = existe mas incompleto · **falta** = não existe.
Testes automatizados: 80 (core). A UI é verificada à mão no app empacotado (`scripts/package_app.sh`).

## Ver e entender as skills
| Item | Estado | Observação |
|---|---|---|
| Cópias idênticas da mesma skill (mesma pasta, tipo e conteúdo) = UM item (`×N`) | **feito** | 1.913 → 1.092 linhas na máquina real. Variante com conteúdo diferente continua separada |
| Texto legível na linha selecionada (branco sobre o realce) | **feito** | Visto com a janela ativa na tabela e na barra lateral; chips de ferramenta corrigidos |
| Tabela com colunas (Nome, Estado, Origem, Ferramentas, Descrição), ordenar por coluna, larguras ajustáveis | **feito** | Descrição tem coluna própria |
| Busca | **feito** | Aproximada (tolerância ajustável) ou Regex; nome, descrição, origem, aviso e, opcionalmente, o conteúdo do SKILL.md |
| Filtros combináveis (ferramenta, tipo, estado, origem) + seleção (tudo/nenhuma/inverter) | **feito** | Falta salvar um filtro como "visão" |
| Avisos explicados (o que é, efeito, o que fazer) | **feito** | 11 códigos. Falta **corrigir** o aviso por você (ex.: encurtar a descrição) |
| Origem real (npx skills / plugin / cópia de plugin / embutida / desconhecida) | **parcial** | Cópia de plugin descoberta por hash igual. Falta: reconhecer outros instaladores (marketplaces de cada ferramenta, `git clone`) |
| Escolher colunas visíveis, agrupar, visões salvas | **feito** | Exportar a lista: falta |
| Ler o SKILL.md dentro do app, buscar no conteúdo | **feito** | Edição pelo app: description e name; o resto abre no editor padrão |
| Orçamento de contexto (tokens por ferramenta) | **feito** | Página da ferramenta: total e as 3 mais pesadas; coluna Tokens; gráfico de evolução |
| Gráficos de evolução | **feito** | Histórico → Evolução (menu Skills → Gráficos, ⌘⇧G): um ponto por dia |

## Ferramentas
| Item | Estado | Observação |
|---|---|---|
| Página da ferramenta (clique na lateral): quem a gerencia (brew, npm, bun, pnpm, instalador próprio, app, Mac App Store), caminho, contagem por tipo de instalação | **feito** | Detecção por caminho do executável; algumas ferramentas só aparecem como "não encontrada" |
| Tirar skills de UMA ferramenta: atalho → remove o atalho; cópia idêntica → Lixeira; pasta própria → Lixeira (desmarcada); atalho quebrado → remove; com desfazer | **feito** | `skills remove -a` NÃO serve (apaga a pasta global e o lock; ver `research.md`) |
| Ferramenta universal (lê `~/.agents/skills` direto) | **feito (só informa)** | Não existe atalho por skill: a única saída é desinstalar ou restringir |
| Arrumar a config da ferramenta (entradas por skill) | **feito** | Codex `config.toml` e Claude `settings.json`: lista, marca órfãs, remove as escolhidas com backup. Outras ferramentas: sem formato por skill conhecido |
| Instalar/atualizar a própria ferramenta (brew/npm...) | **falta** | |
| **Ligar** uma skill a uma ferramenta (criar o atalho) na tela | **feito** | Painel → "Ferramentas…" (plano + aprovação + desfazer) |
| Regra "só estas ferramentas" por skill | **feito** | Editor + alerta "Fora da regra" |

## Agir
| Item | Estado | Observação |
|---|---|---|
| Instalar / atualizar / desinstalar pelo `npx skills` (comando mostrado antes, backup e conferência do lock) | **feito** | Visto até a folha de confirmação; nunca executado de verdade pela tela |
| Reapontar / remover atalhos quebrados, remover atalhos fora da regra, com plano e desfazer | **feito** | |
| Correções automáticas em lote (banner) | **feito** | |
| Restaurar skill perdida de cópia verificada pelo hash do lock | **feito** | Hoje nenhuma skill sua está nessa situação |
| Reconstruir o lock a partir da evidência (diff aprovado) | **feito** | Não aparece: seu lock está íntegro |
| Backups com manifesto, ensaio de restauração, restaurar lock | **feito** | |
| Converter cópia ↔ atalho (ciclo D) | **falta** | |
| Editar SKILL.md (descrição, nome) | **feito** | Painel → "Ler e corrigir o SKILL.md…"; todas as cópias idênticas, com backup |
| Projetos: ver e gerir as skills de um projeto aprovado | **feito (ver)** | Seção Projetos na lateral filtra por projeto; gerir = as mesmas ações da tabela |

## Segurança e robustez
Lock tratado como entrada não confiável, backup antes de qualquer escrita, aprovação de pastas por um portão único, importação de estado validada, três rodadas de revisão externa aplicadas (`research.md`): **feito**.
Pendências conhecidas: cache de hash por (caminho, tamanho, data); uma janela estreita em que a lista pode vir de um scan em andamento depois de mudar tema/restrição.

## Retrospectiva honesta: onde o plano foi abandonado e a sessão andou em círculos
(Escrita pelo modelo que conduziu a sessão, a pedido do usuário. É interpretação do histórico, não certeza; os horários são os dos prompts do usuário.)

**Plano original** (`ROADMAP.md` + handoff das 17:20): 3 achados altos do pi → backup do estado → UI-B (telas e ações) → C (backup verificável) → D (copy↔symlink) → E (reconstruir lock) → cache de hash.

**O que seguiu o plano (19:04–20:45):** altos do pi, backup JSON, empacotar o `.app`, redesenho da UI, ações (links, restaurar, restrição), pastas, CLI na tela, histórico, ciclos C e E. Essa parte entregou coisa visível.

**Quando provavelmente saiu do plano: ~20:57.** Terminado o E, em vez de ir para D, cache de hash e — principalmente — para a lista de funcionalidades que o usuário cobrava (ler/corrigir o SKILL.md, ligar skill a ferramenta, visão por projeto, colunas/filtros livres), o modelo escolheu por conta própria uma rodada de revisão externa (Codex + Cursor, ~21:03–21:15) e depois dois ciclos de correção de segurança sobre código que ele mesmo tinha acabado de escrever (21:15, 21:47). Cada rodada gerava achados no código novo, que gerava mais correção e mais teste. Foi endurecimento sem entrega para o usuário.

**Sinais de que estava em círculos:**
1. Quase todo turno de ~19:57 em diante terminou com "qual vem agora?" / "quer X, Y ou Z?" em vez de executar a lista que o usuário já tinha dado. Isso empurrou a decisão de volta para ele pelo menos 8 vezes.
2. Ciclo repetido "mudar → compilar → reempacotar → reabrir → capturar tela → declarar pronto", validado com cliques que **não ativam a janela**: o estado selecionado/ativo (azul, texto) nunca foi visto. Defeitos óbvios para o usuário (70 cópias da mesma skill, texto ilegível na seleção, texto cortado) sobreviveram a várias rodadas de "pronto".
3. Os mesmos erros mecânicos voltaram (heredoc proibido, `sed` com barra invertida bloqueado, `await` dentro de `#expect`, `Write` com parâmetro errado), cada um custando um turno.
4. Hardening de código recém-escrito antes de existir uso real: o usuário pediu funcionalidade, não mais rodadas de segurança.
5. Resumos longos de "feito" com a lista de pendências no fim, em vez de atacar a pendência.

**Correção de rumo recomendada:** parar revisões externas até as funcionalidades pedidas existirem; ordem fixa do usuário (1 ler/corrigir SKILL.md, 2 ligar skill a ferramenta, 3 visão por projeto, 4 colunas/visões, 5 busca no corpo); validar a UI com a janela ativa (clicar de verdade) antes de dizer "pronto"; não terminar turno com pergunta quando a próxima ação está na lista.

## Auditoria (2026-10-13 00:00): pedidos relidos um a um contra o código
Em ordem de gravidade. Marcar aqui ao entregar.
1. Desligar só no Codex (`[[skills.config]] enabled=false` por caminho do SKILL.md) — hoje só limpa entradas órfãs.
2. Ligar/desligar PLUGIN inteiro do Claude (`enabledPlugins` no settings.json).
3. ~~Skills protegidas~~ FEITO: tabela `skill_protected` (v9, semente do plano), recusa em todo plano de tirar de ferramenta e no desinstalar; botão Proteger/Liberar no painel e na seleção; selo na lista. Teste: `ProtectedTests`.
4. ~~Confirmar se `update` recria atalho~~ CONFIRMADO no fonte (vercel-labs/skills `update.ts`/`add.ts`): `update -g` roda `add -g -y` sem `-a` = todas as ferramentas detectadas. Resposta: `tool_exclusion` (v8) + filtro "Voltaram depois de tiradas" + sugestão "Tirar de novo". Teste: `ReappearedTests`.
5. "Backup de lista": inventário em backup e exportável (CSV/JSON).
6. Editar o SKILL.md inteiro no app (hoje: description e name).
7. Orçamento de contexto gerenciado: limite por ferramenta e alerta.
8. Convenções de nome/tamanho configuráveis.
9. Converter cópia ↔ atalho (ciclo D).
10. Projetos: ações por projeto.
11. Instalar/atualizar pela tela: rodar de verdade uma vez (com o usuário).

Também entregue nesta rodada (visto com a janela ativa): favoritas; Claude sem duplicatas (`ClaudePlugins`: só `installed_plugins.json` e geração com `.meta.json`; nunca `.trash`/`marketplaces`); desligar só no Claude (`skillOverrides`); tirar de várias ferramentas numa leva (plugin nunca vai para a Lixeira); clique direito na lista (filtrar/excluir por coluna), em "Onde aparece" e nas ferramentas da barra lateral; busca na lista do meio; colunas que encolhem; painel da skill à direita (a opção "embaixo" foi tentada e REMOVIDA a pedido: o usuário quer 3 colunas verticais); ícone do app.
**Layout**: a barra lateral esquerda NÃO deve ser mexida (pedido explícito do usuário).

## O que você pediu e ainda não está pronto
1. ~~Corrigir avisos pelo app e ler o SKILL.md~~ FEITO (`SkillDoc` + `SkillDocSheet`): painel → "Ler e corrigir o SKILL.md…" ou "Corrigir aqui…" no aviso. Edita description e "usar o nome da pasta"; grava em todas as cópias idênticas com backup. Visto com a janela ativa (folha aberta numa skill real); o SALVAR só foi provado por teste (o seletor de pastas do sistema não aceita clique automático para aprovar uma pasta de teste).
2. ~~Ligar/desligar uma skill por ferramenta~~ FEITO (`planToolLinks` + `ToolLinksSheet`): painel → "Ferramentas…" (só skills da pasta global). Marcar = criar atalho; desmarcar = remover só o atalho; ferramentas que leem a pasta global direto ficam fixas. Plano revisado na folha de aprovação (com desfazer). Visto com a janela ativa até o plano (humanizer: +codex-home, −bob) e cancelado; aplicar provado por teste.
3. ~~Tirar skill "local" e arrumar a configuração da ferramenta~~ FEITO: página da ferramenta → "Config da ferramenta: N entradas, M sem skill no disco" → Revisar. Codex: 6 órfãs reais achadas; Claude: 55 entradas, 2 sem skill (podem ser embutidas, nunca pré-marcadas). Visto com a janela ativa; remover foi provado por teste.
4. ~~Visão por projeto~~ FEITO (base): seção "Projetos" na barra lateral, um item por projeto aprovado, filtra as skills dele (`CatalogItem.projects`, `CatalogFilter.project`). Hoje há 0 projetos aprovados, então só a dica aparece (vista com a janela ativa). A lista com projetos foi provada por teste, não na tela.
5. ~~Escolher colunas, agrupar, salvar visões~~ FEITO (`SkillTable.swift`, `SavedViews.swift`): "Agrupar por" (estado, origem, tipo, tema, ferramenta) com seções; "Salvar visão…" guarda filtro da lateral + filtros + busca + agrupamento no banco e aparece em "Visões salvas" (clique direito apaga); colunas novas Tipo, Tema, Cópias, Projetos, Tokens (clique direito no cabeçalho), escolha salva. Visto com a janela ativa: agrupar, salvar, reaplicar e o menu de colunas; ligar uma coluna pelo menu não foi confirmado (o clique automático não acerta o menu do sistema).
6. ~~Busca no corpo do SKILL.md~~ FEITO: caixa "Buscar no conteúdo do SKILL.md" ao lado de "Agrupar por"; lê os arquivos fora da main thread, com espera enquanto digita, e conta os ilegíveis. Visto com a janela ativa: "worktree" passa de 6 para 50 resultados.
