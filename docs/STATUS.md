# Estado da implementação (2026-10-12, 21:50)

Legenda: **feito** = existe, testado e visto no app · **parcial** = existe mas incompleto · **falta** = não existe.
Testes automatizados: 80 (core). A UI é verificada à mão no app empacotado (`scripts/package_app.sh`).

## Ver e entender as skills
| Item | Estado | Observação |
|---|---|---|
| Cópias idênticas da mesma skill (mesma pasta, tipo e conteúdo) = UM item (`×N`) | **feito** | 1.913 → 1.092 linhas na máquina real. Variante com conteúdo diferente continua separada |
| Texto legível na linha selecionada (branco sobre o realce) | **parcial** | Implementado (`Tinted`, `SidebarRowView`); **não confirmado visualmente com a janela ativa** (os cliques automáticos não a ativam: a seleção aparece cinza). Confira no app |
| Tabela com colunas (Nome, Estado, Origem, Ferramentas, Descrição), ordenar por coluna, larguras ajustáveis | **feito** | Descrição tem coluna própria |
| Busca | **parcial** | Acha por nome (aproximado), descrição, origem e aviso. Falta busca por regex e por texto do corpo do SKILL.md |
| Filtros combináveis (ferramenta, tipo, estado, origem) + seleção (tudo/nenhuma/inverter) | **feito** | Falta salvar um filtro como "visão" |
| Avisos explicados (o que é, efeito, o que fazer) | **feito** | 11 códigos. Falta **corrigir** o aviso por você (ex.: encurtar a descrição) |
| Origem real (npx skills / plugin / cópia de plugin / embutida / desconhecida) | **parcial** | Cópia de plugin descoberta por hash igual. Falta: reconhecer outros instaladores (marketplaces de cada ferramenta, `git clone`) |
| Escolher colunas visíveis, agrupar, exportar | **falta** | |
| Ler o corpo do SKILL.md dentro do app | **falta** | Hoje só a descrição |
| Orçamento de contexto (tokens por ferramenta) | **falta** | Só existe o aviso "descrição longa" |
| Gráficos de evolução | **falta** | Os dados (`stat_snapshot`) já são gravados |

## Ferramentas
| Item | Estado | Observação |
|---|---|---|
| Página da ferramenta (clique na lateral): quem a gerencia (brew, npm, bun, pnpm, instalador próprio, app, Mac App Store), caminho, contagem por tipo de instalação | **feito** | Detecção por caminho do executável; algumas ferramentas só aparecem como "não encontrada" |
| Tirar skills de UMA ferramenta: atalho → remove o atalho; cópia idêntica → Lixeira; pasta própria → Lixeira (desmarcada); atalho quebrado → remove; com desfazer | **feito** | `skills remove -a` NÃO serve (apaga a pasta global e o lock; ver `research.md`) |
| Ferramenta universal (lê `~/.agents/skills` direto) | **feito (só informa)** | Não existe atalho por skill: a única saída é desinstalar ou restringir |
| Consertar a configuração da ferramenta ao remover skill "local" | **falta** | O app não edita configs (invariante); exigiria conhecer o formato de cada uma |
| Instalar/atualizar a própria ferramenta (brew/npm...) | **falta** | |
| **Ligar** uma skill a uma ferramenta (criar o atalho) na tela | **falta** | O núcleo existe (`LinkOps.planExpose`), sem tela |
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
| Editar SKILL.md (descrição, nome) | **falta** | |
| Projetos: ver e gerir as skills de um projeto aprovado | **parcial** | Aprovar/revogar existe; a tabela mistura escopos e não há visão por projeto |

## Segurança e robustez
Lock tratado como entrada não confiável, backup antes de qualquer escrita, aprovação de pastas por um portão único, importação de estado validada, três rodadas de revisão externa aplicadas (`research.md`): **feito**.
Pendências conhecidas: cache de hash por (caminho, tamanho, data); uma janela estreita em que a lista pode vir de um scan em andamento depois de mudar tema/restrição.

## O que você pediu e ainda não está pronto
1. Corrigir avisos pelo app (editar a descrição) e ler o SKILL.md.
2. Ligar/desligar uma skill por ferramenta (expor).
3. Tirar skill "local" e arrumar a configuração da ferramenta.
4. Visão por projeto.
5. Escolher colunas, agrupar, salvar visões.
