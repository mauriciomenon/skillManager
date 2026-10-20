# Changelog

Formato: [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/). Versoes seguem [SemVer](https://semver.org/lang/pt-BR/).

## [Unreleased]

## [0.2.9] - 2026-10-19

### Fixed
- O que o proprio app desfaz (Desfazer ultimo) nao vira mais aviso "saiu por fora" quando houve um scan entre criar e desfazer
  o atalho. O diario guardava a hora de quando o atalho foi criado, nao a do desfazer.
- O "Atualizar" confere, antes de rodar, se surgiu uma pasta real nova desde que a folha abriu, mesmo com "guardar" desligado
  ou sem nada a guardar; surgiu = o comando nao roda e o plano reabre.
- A versao devolvida ao lugar depois do `skills update` nao fica no diario como "guardada": isso podia esconder uma retirada
  futura feita por outro app.
- "Sairam de ferramentas" (aviso preso): a linha sai sozinha se a skill foi desinstalada de tudo, lembrada como retirada ou
  restringida a outras ferramentas. Skill de plugin com o mesmo nome nao a mantem viva.

## [0.2.8] - 2026-10-19

### Fixed
- Instalar uma skill nova agora instala SO as skills que a listagem previa mostrou e o app conferiu (`--skill`). Antes, o
  repositorio podia ganhar um nome novo entre a listagem e o comando, e ele entrava sem que ninguem tivesse conferido o que
  substituiria. Se a listagem tiver uma linha que o app nao entende, ela conta como nao verificada e a folha mantem o aviso
  em texto.

## [0.2.7] - 2026-10-19

### Added
- Instalar uma skill nova agora lista antes as skills do repositorio (`skills add <fonte> --list`, que nao instala) e, como no
  "Atualizar", avisa e guarda no lixo do app as versoes suas que o `skills` substituiria sem backup. So com o `skills` instalado;
  com runner (npx) a folha mantem o aviso em texto.

### Fixed
- Total e pasta global encolhendo ao mesmo tempo pedem dois aceites, e os dois valem. Antes, aceitar um recusava o outro, e a
  tela nao tinha saida.
- "Sairam de ferramentas": o aviso some sozinho se a ferramenta inteira foi desinstalada; Recolocar sem onde por o atalho recusa
  em vez de aplicar nada; a regra "so estas ferramentas" vale tambem para atalho com nome diferente do destino.
- As versoes guardadas antes do `skills update` entram no diario do app: se uma nao puder voltar, o scan nao a acusa como
  retirada por fora.
- Uma leitura antiga das configs nao sobrescreve mais o estado de uma acao feita depois.
- "Verificada": a copia fora da pasta global tambem e provada no GitHub quando a skill saiu da pasta global.

## [0.2.6] - 2026-10-19

### Added
- "Verificar atualizacoes" agora tambem confere no GitHub o conteudo das skills que o hash do lock nao confirmava sozinho: skill
  na raiz do repositorio (o lock guarda o commit) e repositorio com `metadata.json` (que o `skills` nao copia). As que batem passam
  a "Verificada" e podem ser restauradas sem "mesmo assim". Uma consulta por versao, guardada para sempre.
- Antes de "Atualizar" pelo `skills`, a folha do comando lista as versoes diferentes da mesma skill que o CLI vai apagar em
  ferramentas com pasta propria (Claude, Kiro, Roo, Windsurf...) e, por padrao, guarda essas pastas no lixo do app antes de rodar.
  Antes elas sumiam sem backup.
- Quando uma skill sai de uma ferramenta fora do app (a mao, por outro app ou por acidente), o painel de problemas mostra
  "Sairam de ferramentas desde o ultimo scan". Voce decide: **Recolocar** (atalho da pasta global de volta, com plano e
  desfazer), **Lembrar** (se o `skills update` recolocar, o app propoe tirar de novo) ou **Dispensar**. Vale tambem quando a
  ultima skill da ferramenta sai; o que o proprio app tirou (desfazer, remover atalho, lixo do app) nao vira aviso.
- O detalhe da skill mostra, discretamente, "Outra versao em: ..." quando a mesma skill existe com outro conteudo em outra
  ferramenta, com **Comparar...**.

### Fixed
- Aceitar "pasta global vazia" nao libera mais o resto do inventario sumir junto (plugins, outras ferramentas): esse
  encolhimento pede confirmacao propria.
- O aviso do `skills update` agora conta como risco um clone git (o hash ignora `.git` e os commits locais se perderiam), nao
  perde a protecao inteira se uma skill da pasta global estiver ilegivel (o botao Executar fica desligado se a conferencia
  falhar) e recusa rodar se surgir uma pasta real nova depois de a folha abrir.
- O `skills update` so reinstala quem tem atualizacao. Se o app guardou uma versao sua no lixo e o comando nao a substituiu (ou
  nem rodou), a pasta volta ao lugar sozinha; so fica no lixo a que o `skills` trocou por atalho. Pasta de ferramenta que e atalho
  para dentro da pasta global nunca e movida.
- Aceitar a pasta global vazia e depois o encolhimento do resto nao fica mais num laco de recusa.
- Skill instalada so numa ferramenta cuja pasta nao da para ler (permissao) nao vira mais "orfa".
- "Recolocar" nao se oferece para atalho com nome diferente da pasta que aponta (nao instala outra skill de mesmo nome).
- Instalar uma skill nova avisa que o `skills` substitui sem backup uma skill de mesmo nome nas ferramentas com pasta propria.
- "Recolocar" recusado nao apaga mais a retirada lembrada, e o que o app tirou so esconde o aviso ate o scan seguinte (antes,
  para sempre).
- Se o log do scan falhar, a barra de estado mostra o aviso. Antes ele era apagado logo em seguida.
- Desligar ou religar skills na config (Claude, Codex e as outras), mexer nos plugins do Claude e limpar entradas da config
  guardavam o backup junto com os do lock, onde "Restaurar..." recusava. Agora ficam em configs e voltam com diff em
  **Historico e backups**.
- Reescanear (Cmd-R) agora rele as configs das ferramentas: ligar ou desligar uma skill direto no `settings.json` aparece na hora.
  Cmd-R repetido durante um scan nao abre outra varredura.
- Exportar a lista inteira e importar/exportar decisoes nao congelam mais a janela; passar o mouse no cabecalho da grade nao
  redesenha a grade inteira.
- Quando um comando do `skills` passava do tempo, um processo filho que ignorava o pedido de parada (o `npm` faz isso) podia
  seguir rodando e gravar o lock depois que o app ja tinha conferido o resultado. Agora o app encerra o grupo inteiro de
  processos e so confere o lock depois disso.
- Um duplo clique em "Desfazer ultimo" desfazia tambem a acao anterior. Agora o botao some enquanto o desfazer esta em curso.
- Se uma pasta guardada no lixo do app fosse apagada no Finder, o "Desfazer ultimo" ficava preso naquela acao para sempre e nao
  alcancava as anteriores. Agora o app avisa que a pasta foi apagada, mantem o atalho que a substituiu e libera o botao.
- Se `~/.config` (ou a pasta de uma ferramenta, como `~/.codex`) fosse um atalho para um disco desconectado, as ferramentas
  dali sumiam da lista sem aviso. Agora aparecem como ilegiveis, e o app mantem a ultima lista boa ate o disco voltar.
- Uma config JSON com aninhamento enorme (por exemplo, num repositorio de projeto) derrubava o app. Agora o app recusa ler essa
  config, como faz com qualquer formato que nao entende.
- Uma skill instalada pelo `skills` para uma ferramenta so (por exemplo, `skills add ... -a claude-code`) fica numa pasta real
  dentro da ferramenta, fora da pasta global. O app a tratava como "perdida da pasta global" e oferecia restaura-la, inclusive
  nas correcoes automaticas, criando uma segunda copia. Agora ela aparece em "Fora da pasta global", e copiar para a pasta
  global e opcional e pede confirmacao. O `skillctl doctor` tambem deixou de conta-la como orfa. Uma skill so continua "perdida"
  quando ha um atalho quebrado com o nome dela, sinal de que vivia na pasta global.

## [0.2.5] - 2026-10-16

### Security
- Um SKILL.md que e atalho para fora da pasta da skill (por exemplo, num repositorio de projeto, para `~/.aws/credentials` ou
  `~/.zshrc`) nao e mais lido nem gravado. Antes, "Melhorar a skill..." podia levar o arquivo de fora para o prompt de IA, e
  editar a descricao gravava nele. A lista mostra o motivo. Atalho que fica dentro da pasta continua valendo.
- SKILL.md que nao e arquivo comum (FIFO, `/dev/zero`) ou com mais de 4 MB e recusado: antes podia travar o scan ou esgotar a
  memoria.
- Restaurar config grava so o conteudo que a previa mostrou: backup trocado depois da previa, ou que e atalho, e recusado.
- Config de projeto com um atalho quebrado no caminho nao e gravada (o app subia ate a pasta do projeto e aprovava o alvo).
- Copias de backup de configs ficam so para o usuario (0600): algumas configs guardam chave de API.

### Fixed
- Editor do SKILL.md: o texto fica travado ate o arquivo carregar. Antes, o que se digitava nesse meio-tempo sumia.
- Comando do `skills` parado por tempo esgotado nao aparece mais como "concluido", mesmo que saia com codigo 0.
- Aceitar "pasta global vazia" nao libera mais um encolhimento grande do resto do inventario: esse pede confirmacao propria.
- Cada acao (aplicar, restaurar, desfazer) atualizava as acoes sugeridas duas vezes seguidas, verificando todos os backups e
  refazendo hashes; agora uma. A busca de copias para restaurar fazia uma consulta ao banco por skill perdida; agora uma so.

## [0.2.4] - 2026-10-16

### Fixed
- Grade skills x ferramentas: acompanha a lista do app. Antes, com a grade aberta, um rescan ou um "desligar" feito em
  outra janela nao aparecia nela, e "Aplicar" planejava sobre o estado da abertura. Marcacoes em skill que sumiu, ou que
  ja chegou ao estado marcado, saem.
- Cmd-A num campo de texto da interface classica (busca, tema...) seleciona o texto, como em todo app do Mac. Antes
  selecionava todas as skills. O botao "Selecionar tudo" continua igual.
- Pasta de skills de uma ferramenta que e atalho para um disco desmontado: as skills dela nao somem mais da lista sem
  aviso. O scan para, mantem o ultimo estado e a barra diz qual pasta esta ilegivel.
- Mensagens mais exatas: atalho recusado pelo macOS (pasta sem permissao, disco so leitura) agora diz isso, em vez de
  "ja existe" ou "o disco mudou"; erro de leitura ao comparar uma copia nao aparece mais como "deixou de ser identica";
  "Desfazer ultimo" diz por que cada item nao voltou.
- Editor e folha do SKILL.md, e a abertura do banco, nao travam mais a janela num disco lento.
- A barra de estado nao repete mais o aviso do scan (ex.: "lock AUSENTE") depois de uma acao.
- Grade: passar o mouse no nome de uma ferramenta nao empurra mais a grade para baixo. Antes as celulas andavam sob o
  cursor e o clique podia cair na linha de cima.

## [0.2.3] - 2026-10-15

### Changed
- O app nao repassa mais o `GITHUB_TOKEN`/`GH_TOKEN` ao CLI `skills` por padrao (nao precisa: repositorio publico baixa
  sem token). Para repositorio privado, ligue em Skills > "Repassar GITHUB_TOKEN do ambiente ao CLI skills". O app nao
  guarda token nenhum.
- Repositorio: pastas de IA (`.clawness/`) e estado interno nao sao mais versionados; docs sem caminho pessoal.

## [0.2.2] - 2026-10-15

### Fixed
- "Instalar skill...": Enter com o campo vazio nao roda mais o CLI com origem vazia (antes dava "comando recusado").
- Maquina nova (sem `~/.agents/skills`, sem lock e o app nunca viu um lock): o scan nao aborta mais com "root ilegivel" e
  o primeiro "Instalar skill..." roda e cria o lock. Lock ausente com skills na pasta continua recusado.
- A interface nova abre mesmo com 0 skills (antes mostrava so o aviso da grade), e o Shift-Cmd-C funciona sem skills.
- "Desligar so no Claude" com `settings.json` igual a `{}` nao da mais "Formato inesperado".
- Detalhe da skill: o nome de um projeto aprovado so aparece quando ha acao para ele (antes ficava solto acima do
  "Desligar so no Claude", que e a config global).

- settings.json do Claude: desligar skill e ligar/desligar plugin agora aceitam `{}`, bloco vazio numa linha
  (`"skillOverrides": {}`), CRLF e arquivo ausente (cria). Antes: "Formato inesperado" ou erro cru. Override do usuario
  com outro valor (ex.: "on") e recusado em vez de sobrescrito.

- Pasta global esvaziada de proposito (desinstalou a ultima skill): o app agora pergunta e, confirmado, atualiza a lista.
  Antes o scan era recusado para sempre e a skill removida ficava na lista.
- Tema: Enter com o campo vazio nao apaga mais o tema (remover e so pelo botao "Remover tema").
- Editor do SKILL.md: arquivo com BOM agora salva (antes sempre dava "o arquivo mudou") e mantem o BOM.
- Interface nova: "Aplicar"/Esc na aba Plugins e "Fechar"/Esc na aba Editor fechavam a janela inteira.
- Um settings.json do Claude ilegivel nao apaga mais o estado lido das outras ferramentas (Gemini, OpenCode...).
- config.toml do Codex com CRLF (Windows): a skill aparecia ligada e desligar duplicava o bloco. Agora le e edita
  mantendo o CRLF.
- Skills postas a mao na pasta global, sem nunca ter rodado o CLI: "Instalar" nao pede mais para "restaurar o lock"
  (nao havia lock). Se o app ja viu um lock e ele sumiu, continua recusando.
- Grade sem linhas (filtro vazio) nao abre mais uma janela vazia que pulava para a interface classica: avisa na barra.
- Interface nova: uma barra de status so (Pastas e Historico traziam a deles) e contagem sem o filtro da classica.
- Config YAML (Hermes, omp) com tab depois de `:` nao e mais recusada inteira.

- Backups: edicoes de SKILL.md e de configs nao apagam mais os backups do lock (a limpeza agora e por tipo) e nao impedem
  o backup diario do lock.
- Lixo do app: "Devolver"/"Desfazer" nunca gravam dentro da pasta global; uma linha cortada nao deixa o diario inteiro
  ilegivel; devolver pela aba Lixo nao trava mais o "Desfazer ultimo".
- Atalhos: expor/consertar funciona quando a pasta da ferramenta passa por um atalho (dotfiles/stow) e quando a skill da
  pasta global e ela propria um atalho (skill local em desenvolvimento).
- Lock destruido com falha na restauracao automatica: o app mostra o erro e o caminho do backup (antes dizia "comando
  recusado" e perdia a saida do CLI).
- Seguranca: pasta `node_modules/.bin` de projeto no PATH nao e mais usada como `skills` "instalado". O app nunca repassa
  proxy, agente SSH nem certificados ao CLI (so HOME/idioma/pastas e, para binario confiavel, o token do GitHub).
- Interface nova: o Editor guarda o rascunho nao salvo (trocar de skill/aba ou fechar a janela nao perde mais o texto);
  Shift-Cmd-C e "Ver log" funcionam com a classica fechada; a janela nova inicia o app sozinha; Shift-Cmd-T, "Tirar de ferramentas..." e
  "Ferramentas desta skill..." nao usam mais o filtro/selecao da classica; a aba Recuperacao tem uma barra so.
- A mensagem de uma acao (ex.: "2 recusados") nao some mais atras do rescan que vem depois.
- Lock encolhido depois de desinstalar: a mensagem diz para aceitar a nova contagem, nao para restaurar.
- skillctl: `--baseline` invalido e erro (antes desligava o guard); `outdated` sai com 3 (desatualizadas) ou 4 (sem resposta).
- Restaurar o estado num banco recriado nao descarta mais o historico antigo.

### Added
- Botao "Instalar skill..." no topo da interface nova.
- Desligar no Claude por projeto: grava em `.claude/settings.local.json` do projeto (pessoal, nao muda o settings.json
  do time); le os dois. Codex nao tem como (so le `[[skills.config]]` da config do usuario).

## [0.2.1] - 2026-10-15

### Added
- Licenca GPL v2 (`LICENSE`).

### Fixed
- Tirar uma skill de uma ferramenta cuja pasta e a mesma de outra (ex.: `~/.bob/skills` atalho para `~/.augment/skills`)
  agora e recusado com o motivo; antes tirava das duas.
- Grade: colunas com o nome da ferramenta em vez do id (`codex-home` -> "Codex (~/.codex)", `codex-home:system` ->
  "Codex - embutidas"). A legenda ganha "Nome em azul = le a pasta global"; a explicacao longa foi para o botao "?"
  (Ajuda). Ao passar o mouse ou clicar no nome da ferramenta, uma linha mostra a pasta exata, o que ligar/desligar/remover
  fazem ali e as outras pastas que a mesma ferramenta le.

## [0.2.0] - 2026-10-14

Primeira versao para uso diario. Junta todo o trabalho desde o esqueleto inicial.

### Added
- **Inventario de skills** de cerca de 80 ferramentas (catalogo gerado do upstream do CLI `skills`), da pasta global
  `~/.agents/skills` e dos plugins do Claude. Copias identicas da mesma skill viram um item so (`xN`); origem real
  (npx skills, plugin, copia de plugin, embutida, pasta propria de uma ferramenta, desconhecida).
- **Duas interfaces** no mesmo app: a classica (3 colunas) e a nova (Shift-Cmd-C) com abas Skills, Saude, Ferramentas, Plugins,
  Recuperacao, Atualizacoes, Pastas e projetos, Inventario, Historico e backups e Editor.
- **Grade skills x ferramentas** (Shift-Cmd-T) em tres estados: ligada -> desligada na config -> removida. Selecao de varias
  linhas e colunas, acoes em lote, favoritas e exportar TXT/CSV/XLS/JSON. Nada muda ate "Aplicar".
- **Desligar uma skill na config da ferramenta**, sem tira-la do disco, em 14 ferramentas: Claude Code, Codex, Gemini CLI,
  Qwen Code, Droid, Copilot CLI, Crush, OpenCode, Kilo Code, Hermes, oh-my-pi, Mistral Vibe, pi e OpenClaw. Tambem na config
  de um projeto aprovado. Plugins inteiros do Claude ligam e desligam em "Plugins do Claude...".
- **Lixo do app** (`~/Library/Application Support/SkillManager/trash`) com diario e botao **Devolver**.
- **Aba Atualizacoes**: verifica no GitHub quais skills do lock tem versao nova e atualiza pelo CLI `skills`.
- **Copia -> atalho**: troca copias identicas espalhadas pelas ferramentas por atalhos para a pasta global.
- **Projetos**: aprovar pastas de projeto, filtrar por projeto, ligar e tirar uma skill global num projeto.
- Ligar/desligar o atalho de uma skill por ferramenta; tirar de varias ferramentas numa leva; restringir a ferramentas
  ("Fora da regra"); proteger skill; favoritas; temas.
- **Editor do SKILL.md** (arquivo inteiro, validacao do cabecalho) e correcao rapida de nome e descricao; comparar copias
  divergentes.
- **Saude**: problemas por tipo com o que o app faz para cada um, regras de nome e descricao configuraveis, orcamento de
  contexto (tokens) por ferramenta com limite.
- Busca aproximada ou regex, inclusive no conteudo do SKILL.md; colunas escolhiveis, agrupar por campo e visoes salvas.
- Instalar, atualizar e desinstalar pelo CLI `skills`, mostrando o comando antes, com conferencia do lock antes e depois.
- Backups verificaveis (manifesto SHA-256, ensaio de restauracao) do lock, das configs principais e das decisoes do app;
  restaurar lock e configs com diff; reconstruir o lock a partir da evidencia; restaurar skill perdida de copia conferida
  pelo hash do lock.
- Historico, log, graficos de evolucao; exportar a lista inteira; exportar e importar decisoes para outra maquina.
- **Arquivo da skill**: antes de `skills update`/`remove`, o app guarda o SKILL.md (ate 256 KB) e a entrada do lock de cada
  skill atingida em `skill-archive/<nome>/<ISO>.json`; o detalhe da skill lista as versoes com **Copiar SKILL.md**.
- **Conferencia depois do update**: depois de `skills update`/`add`, o relatorio e a barra de estado dizem quais skills
  sairam do lock ou ficaram sem SKILL.md valido na pasta global.
- **Exportar prompt para IA** no clique direito da skill: melhorar, corrigir (com os avisos do app) ou avaliar se e seguro
  apagar; Markdown com os dados da skill e o SKILL.md (ate 64 KB), copiado e com opcao de salvar `.md`. Nada e enviado.
- `skillctl` (somente leitura): `doctor`, `plan`, `outdated`, `state-backup`, `state-restore`.
- Empacotamento sem Xcode: `scripts/package_app.sh` gera `build/SkillManager.app` com icone.

### Changed
- Pastas tiradas de uma ferramenta vao para o lixo do app, nao mais para a Lixeira do macOS.
- Editar config de ferramenta e textual minimo: so as linhas da chave mudam; comentarios, ordem e recuo ficam.
- Janela principal de instancia unica; folhas abrem na janela que as pediu.
- Textos da interface em portugues claro (pasta global, atalho, desinstalar), sem jargao.

### Fixed
- Dez rodadas de revisao externa (Codex, Cursor, Devin, pi, omp, opencode, Hermes, Grok) aplicadas, cada achado conferido
  no codigo e os graves com teste de regressao. Entre eles:
  - nunca mover a pasta global para o lixo, nem quando a pasta de uma ferramenta vira atalho para ela depois do plano;
  - a grade nao tira uma skill de projeto pelo nome (podia tirar outra global com o mesmo nome);
  - restaurar ou reconstruir o lock recusa enquanto o CLI `skills` esta rodando;
  - historico que nao grava desfaz na hora o que a acao mudou;
  - editores de TOML, YAML, JSON/JSONC e JSON5 respeitam strings de varias linhas, chaves com aspas e comentarios, e recusam
    o que nao entendem;
  - o cabecalho do SKILL.md so termina num `---` na coluna 0;
  - pasta ilegivel nao vira "vazia" nem "sem SKILL.md"; pasta oculta conhecida pelo lock (`.clawness`) nao e orfa;
  - diario do lixo sobrevive a uma linha cortada no meio;
  - exportacao CSV/XLS sem formulas; SKILL.md de terceiros so abre como texto.
- Desempenho: lista, contagens e grade sem travar (caches, uma view de clique por linha da grade).
