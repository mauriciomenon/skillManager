# Changelog

Formato: [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/). Versões seguem [SemVer](https://semver.org/lang/pt-BR/).

## [Unreleased]

### Fixed
- Quando um comando do `skills` passava do tempo, um processo filho que ignorava o pedido de parada (o `npm` faz isso) podia
  seguir rodando e gravar o lock depois que o app já tinha conferido o resultado. Agora o app encerra o grupo inteiro de
  processos e só confere o lock depois disso.
- Um duplo clique em "Desfazer último" desfazia também a ação anterior. Agora o botão some enquanto o desfazer está em curso.
- Se uma pasta guardada no lixo do app fosse apagada no Finder, o "Desfazer último" ficava preso naquela ação para sempre e não
  alcançava as anteriores. Agora o app avisa que a pasta foi apagada, mantém o atalho que a substituiu e libera o botão.
- Se `~/.config` (ou a pasta de uma ferramenta, como `~/.codex`) fosse um atalho para um disco desconectado, as ferramentas
  dali sumiam da lista sem aviso. Agora aparecem como ilegíveis, e o app mantém a última lista boa até o disco voltar.
- Uma config JSON com aninhamento enorme (por exemplo, num repositório de projeto) derrubava o app. Agora o app recusa ler essa
  config, como faz com qualquer formato que não entende.
- Uma skill instalada pelo `skills` para uma ferramenta só (por exemplo, `skills add … -a claude-code`) fica numa pasta real
  dentro da ferramenta, fora da pasta global. O app a tratava como "perdida da pasta global" e oferecia restaurá-la, inclusive
  nas correções automáticas, criando uma segunda cópia. Agora ela aparece em "Fora da pasta global", e copiar para a pasta
  global é opcional e pede confirmação. O `skillctl doctor` também deixou de contá-la como órfã. Uma skill só continua "perdida"
  quando há um atalho quebrado com o nome dela, sinal de que vivia na pasta global.

## [0.2.5] - 2026-10-16

### Security
- Um SKILL.md que é atalho para fora da pasta da skill (por exemplo, num repositório de projeto, para `~/.aws/credentials` ou
  `~/.zshrc`) não é mais lido nem gravado. Antes, "Melhorar a skill…" podia levar o arquivo de fora para o prompt de IA, e
  editar a descrição gravava nele. A lista mostra o motivo. Atalho que fica dentro da pasta continua valendo.
- SKILL.md que não é arquivo comum (FIFO, `/dev/zero`) ou com mais de 4 MB é recusado: antes podia travar o scan ou esgotar a
  memória.
- Restaurar config grava só o conteúdo que a prévia mostrou: backup trocado depois da prévia, ou que é atalho, é recusado.
- Config de projeto com um atalho quebrado no caminho não é gravada (o app subia até a pasta do projeto e aprovava o alvo).
- Cópias de backup de configs ficam só para o usuário (0600): algumas configs guardam chave de API.

### Fixed
- Editor do SKILL.md: o texto fica travado até o arquivo carregar. Antes, o que se digitava nesse meio-tempo sumia.
- Comando do `skills` parado por tempo esgotado não aparece mais como "concluído", mesmo que saia com código 0.
- Aceitar "pasta global vazia" não libera mais um encolhimento grande do resto do inventário: esse pede confirmação própria.
- Cada ação (aplicar, restaurar, desfazer) atualizava as ações sugeridas duas vezes seguidas, verificando todos os backups e
  refazendo hashes; agora uma. A busca de cópias para restaurar fazia uma consulta ao banco por skill perdida; agora uma só.

## [0.2.4] - 2026-10-16

### Fixed
- Grade skills × ferramentas: acompanha a lista do app. Antes, com a grade aberta, um rescan ou um "desligar" feito em
  outra janela não aparecia nela, e "Aplicar" planejava sobre o estado da abertura. Marcações em skill que sumiu, ou que
  já chegou ao estado marcado, saem.
- ⌘A num campo de texto da interface clássica (busca, tema...) seleciona o texto, como em todo app do Mac. Antes
  selecionava todas as skills. O botão "Selecionar tudo" continua igual.
- Pasta de skills de uma ferramenta que é atalho para um disco desmontado: as skills dela não somem mais da lista sem
  aviso. O scan para, mantém o último estado e a barra diz qual pasta está ilegível.
- Mensagens mais exatas: atalho recusado pelo macOS (pasta sem permissão, disco só leitura) agora diz isso, em vez de
  "já existe" ou "o disco mudou"; erro de leitura ao comparar uma cópia não aparece mais como "deixou de ser idêntica";
  "Desfazer último" diz por que cada item não voltou.
- Editor e folha do SKILL.md, e a abertura do banco, não travam mais a janela num disco lento.
- A barra de estado não repete mais o aviso do scan (ex.: "lock AUSENTE") depois de uma ação.
- Grade: passar o mouse no nome de uma ferramenta não empurra mais a grade para baixo. Antes as células andavam sob o
  cursor e o clique podia cair na linha de cima.

## [0.2.3] - 2026-10-15

### Changed
- O app não repassa mais o `GITHUB_TOKEN`/`GH_TOKEN` ao CLI `skills` por padrão (não precisa: repositório público baixa
  sem token). Para repositório privado, ligue em Skills > "Repassar GITHUB_TOKEN do ambiente ao CLI skills". O app não
  guarda token nenhum.
- Repositório: pastas de IA (`.clawness/`) e estado interno não são mais versionados; docs sem caminho pessoal.

## [0.2.2] - 2026-10-15

### Fixed
- "Instalar skill…": Enter com o campo vazio não roda mais o CLI com origem vazia (antes dava "comando recusado").
- Máquina nova (sem `~/.agents/skills`, sem lock e o app nunca viu um lock): o scan não aborta mais com "root ilegível" e
  o primeiro "Instalar skill…" roda e cria o lock. Lock ausente com skills na pasta continua recusado.
- A interface nova abre mesmo com 0 skills (antes mostrava só o aviso da grade), e o ⇧⌘C funciona sem skills.
- "Desligar só no Claude" com `settings.json` igual a `{}` não dá mais "Formato inesperado".
- Detalhe da skill: o nome de um projeto aprovado só aparece quando há ação para ele (antes ficava solto acima do
  "Desligar só no Claude", que é a config global).

- settings.json do Claude: desligar skill e ligar/desligar plugin agora aceitam `{}`, bloco vazio numa linha
  (`"skillOverrides": {}`), CRLF e arquivo ausente (cria). Antes: "Formato inesperado" ou erro cru. Override do usuário
  com outro valor (ex.: "on") é recusado em vez de sobrescrito.

- Pasta global esvaziada de propósito (desinstalou a última skill): o app agora pergunta e, confirmado, atualiza a lista.
  Antes o scan era recusado para sempre e a skill removida ficava na lista.
- Tema: Enter com o campo vazio não apaga mais o tema (remover é só pelo botão "Remover tema").
- Editor do SKILL.md: arquivo com BOM agora salva (antes sempre dava "o arquivo mudou") e mantém o BOM.
- Interface nova: "Aplicar"/Esc na aba Plugins e "Fechar"/Esc na aba Editor fechavam a janela inteira.
- Um settings.json do Claude ilegível não apaga mais o estado lido das outras ferramentas (Gemini, OpenCode...).
- config.toml do Codex com CRLF (Windows): a skill aparecia ligada e desligar duplicava o bloco. Agora lê e edita
  mantendo o CRLF.
- Skills postas à mão na pasta global, sem nunca ter rodado o CLI: "Instalar" não pede mais para "restaurar o lock"
  (não havia lock). Se o app já viu um lock e ele sumiu, continua recusando.
- Grade sem linhas (filtro vazio) não abre mais uma janela vazia que pulava para a interface clássica: avisa na barra.
- Interface nova: uma barra de status só (Pastas e Histórico traziam a deles) e contagem sem o filtro da clássica.
- Config YAML (Hermes, omp) com tab depois de `:` não é mais recusada inteira.

- Backups: edições de SKILL.md e de configs não apagam mais os backups do lock (a limpeza agora é por tipo) e não impedem
  o backup diário do lock.
- Lixo do app: "Devolver"/"Desfazer" nunca gravam dentro da pasta global; uma linha cortada não deixa o diário inteiro
  ilegível; devolver pela aba Lixo não trava mais o "Desfazer último".
- Atalhos: expor/consertar funciona quando a pasta da ferramenta passa por um atalho (dotfiles/stow) e quando a skill da
  pasta global é ela própria um atalho (skill local em desenvolvimento).
- Lock destruído com falha na restauração automática: o app mostra o erro e o caminho do backup (antes dizia "comando
  recusado" e perdia a saída do CLI).
- Segurança: pasta `node_modules/.bin` de projeto no PATH não é mais usada como `skills` "instalado". O app nunca repassa
  proxy, agente SSH nem certificados ao CLI (só HOME/idioma/pastas e, para binário confiável, o token do GitHub).
- Interface nova: o Editor guarda o rascunho não salvo (trocar de skill/aba ou fechar a janela não perde mais o texto);
  ⇧⌘C e "Ver log" funcionam com a clássica fechada; a janela nova inicia o app sozinha; ⇧⌘T, "Tirar de ferramentas…" e
  "Ferramentas desta skill…" não usam mais o filtro/seleção da clássica; a aba Recuperação tem uma barra só.
- A mensagem de uma ação (ex.: "2 recusados") não some mais atrás do rescan que vem depois.
- Lock encolhido depois de desinstalar: a mensagem diz para aceitar a nova contagem, não para restaurar.
- skillctl: `--baseline` inválido é erro (antes desligava o guard); `outdated` sai com 3 (desatualizadas) ou 4 (sem resposta).
- Restaurar o estado num banco recriado não descarta mais o histórico antigo.

### Added
- Botão "Instalar skill…" no topo da interface nova.
- Desligar no Claude por projeto: grava em `.claude/settings.local.json` do projeto (pessoal, não muda o settings.json
  do time); lê os dois. Codex não tem como (só lê `[[skills.config]]` da config do usuário).

## [0.2.1] - 2026-10-15

### Added
- Licença GPL v2 (`LICENSE`).

### Fixed
- Tirar uma skill de uma ferramenta cuja pasta é a mesma de outra (ex.: `~/.bob/skills` atalho para `~/.augment/skills`)
  agora é recusado com o motivo; antes tirava das duas.
- Grade: colunas com o nome da ferramenta em vez do id (`codex-home` → "Codex (~/.codex)", `codex-home:system` →
  "Codex · embutidas"). A legenda ganha "Nome em azul = lê a pasta global"; a explicação longa foi para o botão "?"
  (Ajuda). Ao passar o mouse ou clicar no nome da ferramenta, uma linha mostra a pasta exata, o que ligar/desligar/remover
  fazem ali e as outras pastas que a mesma ferramenta lê.

## [0.2.0] - 2026-10-14

Primeira versão para uso diário. Junta todo o trabalho desde o esqueleto inicial.

### Added
- **Inventário de skills** de cerca de 80 ferramentas (catálogo gerado do upstream do CLI `skills`), da pasta global
  `~/.agents/skills` e dos plugins do Claude. Cópias idênticas da mesma skill viram um item só (`×N`); origem real
  (npx skills, plugin, cópia de plugin, embutida, pasta própria de uma ferramenta, desconhecida).
- **Duas interfaces** no mesmo app: a clássica (3 colunas) e a nova (⇧⌘C) com abas Skills, Saúde, Ferramentas, Plugins,
  Recuperação, Atualizações, Pastas e projetos, Inventário, Histórico e backups e Editor.
- **Grade skills × ferramentas** (⇧⌘T) em três estados: ligada → desligada na config → removida. Seleção de várias
  linhas e colunas, ações em lote, favoritas e exportar TXT/CSV/XLS/JSON. Nada muda até "Aplicar".
- **Desligar uma skill na config da ferramenta**, sem tirá-la do disco, em 14 ferramentas: Claude Code, Codex, Gemini CLI,
  Qwen Code, Droid, Copilot CLI, Crush, OpenCode, Kilo Code, Hermes, oh-my-pi, Mistral Vibe, pi e OpenClaw. Também na config
  de um projeto aprovado. Plugins inteiros do Claude ligam e desligam em "Plugins do Claude…".
- **Lixo do app** (`~/Library/Application Support/SkillManager/trash`) com diário e botão **Devolver**.
- **Aba Atualizações**: verifica no GitHub quais skills do lock têm versão nova e atualiza pelo CLI `skills`.
- **Cópia → atalho**: troca cópias idênticas espalhadas pelas ferramentas por atalhos para a pasta global.
- **Projetos**: aprovar pastas de projeto, filtrar por projeto, ligar e tirar uma skill global num projeto.
- Ligar/desligar o atalho de uma skill por ferramenta; tirar de várias ferramentas numa leva; restringir a ferramentas
  ("Fora da regra"); proteger skill; favoritas; temas.
- **Editor do SKILL.md** (arquivo inteiro, validação do cabeçalho) e correção rápida de nome e descrição; comparar cópias
  divergentes.
- **Saúde**: problemas por tipo com o que o app faz para cada um, regras de nome e descrição configuráveis, orçamento de
  contexto (tokens) por ferramenta com limite.
- Busca aproximada ou regex, inclusive no conteúdo do SKILL.md; colunas escolhíveis, agrupar por campo e visões salvas.
- Instalar, atualizar e desinstalar pelo CLI `skills`, mostrando o comando antes, com conferência do lock antes e depois.
- Backups verificáveis (manifesto SHA-256, ensaio de restauração) do lock, das configs principais e das decisões do app;
  restaurar lock e configs com diff; reconstruir o lock a partir da evidência; restaurar skill perdida de cópia conferida
  pelo hash do lock.
- Histórico, log, gráficos de evolução; exportar a lista inteira; exportar e importar decisões para outra máquina.
- **Arquivo da skill**: antes de `skills update`/`remove`, o app guarda o SKILL.md (até 256 KB) e a entrada do lock de cada
  skill atingida em `skill-archive/<nome>/<ISO>.json`; o detalhe da skill lista as versões com **Copiar SKILL.md**.
- **Conferência depois do update**: depois de `skills update`/`add`, o relatório e a barra de estado dizem quais skills
  saíram do lock ou ficaram sem SKILL.md válido na pasta global.
- **Exportar prompt para IA** no clique direito da skill: melhorar, corrigir (com os avisos do app) ou avaliar se é seguro
  apagar; Markdown com os dados da skill e o SKILL.md (até 64 KB), copiado e com opção de salvar `.md`. Nada é enviado.
- `skillctl` (somente leitura): `doctor`, `plan`, `outdated`, `state-backup`, `state-restore`.
- Empacotamento sem Xcode: `scripts/package_app.sh` gera `build/SkillManager.app` com ícone.

### Changed
- Pastas tiradas de uma ferramenta vão para o lixo do app, não mais para a Lixeira do macOS.
- Editar config de ferramenta é textual mínimo: só as linhas da chave mudam; comentários, ordem e recuo ficam.
- Janela principal de instância única; folhas abrem na janela que as pediu.
- Textos da interface em português claro (pasta global, atalho, desinstalar), sem jargão.

### Fixed
- Dez rodadas de revisão externa (Codex, Cursor, Devin, pi, omp, opencode, Hermes, Grok) aplicadas, cada achado conferido
  no código e os graves com teste de regressão. Entre eles:
  - nunca mover a pasta global para o lixo, nem quando a pasta de uma ferramenta vira atalho para ela depois do plano;
  - a grade não tira uma skill de projeto pelo nome (podia tirar outra global com o mesmo nome);
  - restaurar ou reconstruir o lock recusa enquanto o CLI `skills` está rodando;
  - histórico que não grava desfaz na hora o que a ação mudou;
  - editores de TOML, YAML, JSON/JSONC e JSON5 respeitam strings de várias linhas, chaves com aspas e comentários, e recusam
    o que não entendem;
  - o cabeçalho do SKILL.md só termina num `---` na coluna 0;
  - pasta ilegível não vira "vazia" nem "sem SKILL.md"; pasta oculta conhecida pelo lock (`.clawness`) não é órfã;
  - diário do lixo sobrevive a uma linha cortada no meio;
  - exportação CSV/XLS sem fórmulas; SKILL.md de terceiros só abre como texto.
- Desempenho: lista, contagens e grade sem travar (caches, uma view de clique por linha da grade).
