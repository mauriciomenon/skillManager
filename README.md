# Skill Manager

App para macOS que mostra e organiza as **skills** de agentes de codigo (Claude Code, Codex, Gemini CLI, opencode e muitas
outras) num lugar so. Ele le o que ja existe no disco - a pasta global `~/.agents/skills` do CLI `skills`
(`npx skills`), as pastas de cada ferramenta do catalogo (cerca de 80) e os plugins do Claude - e ajuda a ligar, desligar, tirar e consertar sem
apagar nada que nao de para devolver.

O app **delega, nao possui**: instalar, atualizar e desinstalar e sempre o CLI `skills`; o app so cria e remove atalhos
(symlinks), edita a config das ferramentas com backup e guarda o proprio indice num banco SQLite que pode ser apagado sem
perder nenhuma skill.

Requisitos: macOS 14 ou mais novo. Para empacotar a partir do codigo: Swift 6 (Xcode ou Command Line Tools).

## Instalar

**Pelo zip da release:** baixe `SkillManager.zip` da pagina de releases do repositorio, descompacte e arraste
`SkillManager.app` para `Aplicativos`. A assinatura e ad-hoc (sem notarizacao): na primeira vez, clique com o botao direito
no app -> **Abrir** e confirme.

**Pelo codigo:**

```sh
scripts/package_app.sh        # gera build/SkillManager.app (build release + icone + assinatura ad-hoc)
open build/SkillManager.app
```

Para desenvolver: `swift build` e `swift test`.

## As duas interfaces

O mesmo app tem duas janelas que mostram o mesmo estado:

- **Classica** (janela "Skill Manager", 3 colunas): barra lateral com filtros, ferramentas, projetos e visoes salvas; lista
  de skills no meio; painel da skill a direita.
- **Nova** (menu **Skills -> Abrir a interface nova...**, Shift-Cmd-C): abas **Skills**, **Saude**, **Ferramentas**, **Plugins**,
  **Recuperacao**, **Atualizacoes**, **Pastas e projetos**, **Inventario**, **Historico e backups** e **Editor**.
  Para abri-la sempre: **Skills -> Abrir a interface nova ao iniciar**.

Atalhos do menu **Skills**: **Reescanear** (Cmd-R), **Grade skills x ferramentas...** (Shift-Cmd-T), **Ver log** (Shift-Cmd-L),
**Graficos de evolucao** (Shift-Cmd-G), **Plugins do Claude...**, **Exportar a lista inteira** (TXT/CSV/XLS/JSON),
**Exportar decisoes (outra maquina)...** e **Importar decisoes...**.

## Fluxos principais

### Grade skills x ferramentas (3 estados)

**Skills -> Grade skills x ferramentas...** abre uma grade com uma linha por skill e uma coluna por ferramenta. Cada clique
numa celula passa pelos estados **ligada -> desligada na config -> removida -> ligada**: desligar vem sempre antes de
remover. A legenda mostra **ligada**, **desligada na config**, **fora da restricao** e **nao ve**; as marcacoes pendentes
aparecem como **ligar**, **desligar** e **remover**.

- Selecao: clique no nome da skill ou no nome inclinado da ferramenta; Cmd soma, Shift estende. A barra de selecao oferece
  **Ligar**, **Desligar na config**, **Remover**, **Voltar ao atual** e **Limpar selecao** para o lote inteiro
  (tambem no clique direito).
- **So marca; nada muda ate "Aplicar".** O botao **Aplicar (N)** grava a config, tira o que foi marcado para remover e abre
  uma proposta para os atalhos novos. **Limpar marcacoes** descarta tudo.
- Rodape: **Exibir** **Todas as ferramentas** / **So favoritas**, **Favoritas...** (so muda o que a grade mostra) e
  **Exportar** (TXT/CSV/XLS/JSON das linhas e colunas mostradas).
- O que a grade recusa (protegida, fora da restricao, plugin, ferramenta que le a pasta global direto, skill de projeto)
  aparece em **Nao da: ...**.
- A linha acima da grade diz a pasta da ferramenta sob o mouse e o que cada acao faz nela.
- A grade acompanha a lista do app: um rescan ou um "desligar" feito em outra janela aparece nela; marcacao que ja foi
  cumprida sai sozinha.

### Desligar na config de cada ferramenta

Desligar mantem a skill no disco e so avisa a ferramenta para nao carrega-la. O app sabe editar a config de 14 ferramentas:

| Ferramenta | Arquivo (no HOME) | Chave |
|---|---|---|
| Claude Code | `.claude/settings.json` | `skillOverrides` (e `enabledPlugins` para plugins inteiros) |
| Codex | `.codex/config.toml` | `[[skills.config]]` com `path` e `enabled = false` |
| Gemini CLI | `.gemini/settings.json` | `skills.disabled` |
| Qwen Code | `.qwen/settings.json` | `skills.disabled` |
| Droid (Factory) | `.factory/settings.json` | `disabledSkills` |
| Copilot CLI | `.copilot/settings.json` | `disabledSkills` (`ignoredSkillsLocations` e so lido) |
| Crush | `.config/crush/crush.json` | `options.disabled_skills` |
| OpenCode | `.config/opencode/opencode.json` | `permission.skill.<nome> = "deny"` |
| Kilo Code | `.config/kilo/kilo.jsonc` | `permission.skill.<nome> = "deny"` |
| Hermes | `.hermes/config.yaml` | `skills.disabled` |
| oh-my-pi | `.omp/agent/config.yml` | `skills.ignoredSkills` |
| Mistral Vibe | `.vibe/config.toml` | `disabled_skills` |
| pi | `.pi/agent/settings.json` | `skills` com `-<caminho>` |
| OpenClaw | `.openclaw/openclaw.json` | `skills.entries.<nome>.enabled = false` |

Quase todas tambem tem config **por projeto** (num projeto aprovado): no detalhe da skill na aba **Skills**,
**Desligar no <ferramenta> neste projeto** / **Religar no <ferramenta> neste projeto**.

**Sem interruptor por skill** (o app nao edita; a saida e **Remover** o atalho na grade ou em **Tirar de ferramentas...**):
Cline (desliga gravando no proprio SKILL.md, que e compartilhado), VS Code (Copilot Chat), Junie, OpenHands e Augment (so pela
interface deles), Zed e Kiro (so bloqueio parcial ou lista de permitidas), Tabnine CLI (caminho da config nao documentado),
Cursor, Windsurf/Devin CLI, Roo, Kimi, Goose, Continue, Amp, Warp, Rovo Dev, Auggie CLI e Grok Build (nao existe).
Detalhes e fontes: `docs/tool-skill-configs.md`.

No detalhe da skill: **Desligar so no <ferramenta>** / **Religar no <ferramenta>**. A edicao e textual minima: so as linhas da
chave mudam; ordem, recuo, comentarios e strings de varias linhas ficam. Arquivo em forma que o app nao entende inteiro e
**recusado** ("Formato inesperado ...: nada foi alterado. Edite a mao.").

### Lixo do app e Devolver

Pasta real tirada de uma ferramenta (copia identica, pasta propria) vai para o **lixo do app** em
`~/Library/Application Support/SkillManager/trash/`, nao para a Lixeira do macOS. Cada movimento entra no diario
`trash/journal.jsonl`, fora do banco. Na aba **Recuperacao**, **Lixo do app: N pasta(s)** lista o que esta la com
**Devolver** (volta so se o lugar de origem estiver livre; nunca sobrescreve) e **Mostrar no Finder**.
**Desfazer ultimo** (na barra de estado, nas duas interfaces) volta a ultima leva inteira: atalhos, pastas do lixo e o que ela
desligou na config.
Skill instalada pelo `skills` numa ferramenta so (pasta real dentro dela) aparece em **Fora da pasta global**: nao e perdida;
**Copiar para a pasta global...** e opcional e pede confirmacao. "Perdida" e so a que deixou um atalho quebrado com o nome dela.
Skill que saiu de uma ferramenta fora do app aparece no painel de problemas em **Sairam de ferramentas desde o ultimo scan**:
**Recolocar** (foi engano: atalho da pasta global de volta, revisado e com desfazer), **Lembrar** (vira retirada; se voltar,
o app propoe tirar de novo) ou **Dispensar**. O app nao desfaz nada sozinho.

### Aba Atualizacoes

**Verificar no GitHub** compara cada skill do lock do `skills` com o repositorio de origem (sem login, so quando voce pede).
Cada linha diz **nova versao**, **em dia** ou **sem resposta**; **Atualizar...** numa skill ou
**Atualizar todas as desatualizadas (N)...** roda `skills update` pelo CLI, mostrando o comando antes. Enquanto o CLI roda os
botoes ficam travados. Se o lock nao estiver integro, nada e consultado.
O `skills update` reinstala em toda ferramenta detectada e, nas que tem pasta propria, apaga a pasta real que estiver la. A folha
do comando lista as versoes diferentes que seriam apagadas e, por padrao, as guarda antes no lixo do app.
Na mesma verificacao, o app confere no GitHub (ate 15 consultas) o conteudo das skills que o hash do lock nao confirmava sozinho
(skill na raiz do repositorio, repositorio com `metadata.json`). O resultado fica guardado; as que batem viram **Verificada**.
Depois de `skills update` (e de `skills add`), o app confere se cada skill atingida continua no lock e na pasta global com
um SKILL.md legivel e cabecalho valido. As que sumiram ou quebraram aparecem no relatorio do comando e na barra de estado
("N skill(s) sumiram depois do update: ..."); o texto de antes esta no **Arquivo da skill**.

### Arquivo da skill

Antes de cada `skills update` ou `skills remove`, o app grava para cada skill atingida um JSON pequeno em
`~/Library/Application Support/SkillManager/skill-archive/<nome>/<data ISO>.json`: nome, descricao, pasta, a entrada do lock
(source, sourceUrl, skillPath, skillFolderHash), o hash da pasta e o **texto do SKILL.md** (ate 256 KB; acima disso, so os
metadados). So o SKILL.md, nunca os outros arquivos. Se gravar falhar, o comando nao roda. No detalhe da skill (aba
**Skills**), a secao **Arquivo da skill** lista as versoes guardadas com **Copiar SKILL.md** e **Mostrar no Finder**.

### Copia -> atalho

Copias identicas de uma skill da pasta global espalhadas pelas pastas das ferramentas podem virar atalho:
**Trocar por atalho...** na barra de copias identicas da aba **Saude** (todas) ou **Trocar copias por atalho...** no detalhe
da skill na aba **Skills**; a folha confirma com **Trocar por atalho**. A copia vai para o lixo do app (so se
o conteudo ainda for identico, conferido por hash) e no lugar fica um atalho para `~/.agents/skills/<nome>`. Desfazer
devolve a copia. O caminho inverso (atalho -> copia) nao existe de proposito: duplicaria a pasta global.

### Projetos

Projetos so entram quando voce aprova: aba **Pastas e projetos** -> **Adicionar projeto...** (ou **Aprovar projeto** numa
pasta encontrada). O app nunca varre o HOME. Depois disso, a secao **Projetos** da barra lateral filtra as skills do projeto,
e o detalhe da skill oferece **Ligar neste projeto...** e **Tirar deste projeto...** (so atalhos para skills da pasta global).

### Outros

- **Ferramentas desta skill...**: liga/desliga o atalho de uma skill em cada ferramenta, com plano e aprovacao.
- **Tirar de ferramentas...**: tira as skills selecionadas de varias ferramentas numa leva so.
- **Restringir a ferramentas...**: regra "so estas ferramentas"; exposicao fora dela vira alerta **Fora da regra**.
- **Proteger**: nenhuma acao tira a skill de ferramenta nem a desinstala.
- **Instalar skill...** e **Desinstalar de todas as ferramentas...**: pelo CLI `skills`. Ao instalar, o app lista antes as skills
  do repositorio (`skills add --list`, sem instalar), avisa quais versoes suas seriam substituidas, guarda-as no lixo do app e
  instala so as skills listadas.
- Aba **Editor**: o SKILL.md inteiro, com validacao do cabecalho antes de salvar.
- **Exportar prompt para IA** (clique direito na linha da skill, nas duas interfaces): **Melhorar a skill...**,
  **Corrigir a skill...** (com os avisos do app) e **Apagar a skill...** (pede a IA para avaliar dependencias, duplicatas e
  ferramentas e dar os passos seguros, sem apagar nada). O prompt em Markdown traz nome, caminhos, origem, ferramentas,
  avisos e o SKILL.md (ate 64 KB); vai para a area de transferencia e, se quiser, para um `.md` (**Salvar .md...**).
  O app nunca envia o texto a lugar nenhum.

## Modelo de seguranca

- **Backup antes de qualquer escrita em arquivo de terceiros** (lock do `skills`, configs das ferramentas, SKILL.md):
  `Backup.safeEdit` tira um snapshot com nome ISO e manifesto de hash, recusa se o arquivo mudou durante a edicao, grava
  de forma atomica e devolve as permissoes originais. Arquivo novo nasce com `Backup.createNew` (atomico, sem sobrescrever).
- **Recusa em vez de gravar errado**: config que o leitor nao entende por inteiro, lock que nao esta integro, copia que
  deixou de ser identica, lugar de origem ocupado, pasta que virou a pasta global - o app para e diz por que.
- **So atalhos**: expor, consertar e remover mexem apenas em symlinks, com plano -> aprovacao -> aplicacao revalidada e desfazer.
  Pasta real so sai para o lixo do app, com diario.
- **Lock do `skills`**: tratado como entrada nao confiavel; integridade conferida antes e depois de cada comando do CLI;
  backup validado e restauracao automatica se o CLI o destruir.
- **Ambiente do CLI**: o `skills` roda so com HOME, idioma e as pastas das ferramentas. Nunca recebe proxy, agente SSH
  nem certificados. Token do GitHub: desligado por padrao (Skills > "Repassar GITHUB_TOKEN do ambiente ao CLI skills",
  so para repositorio privado); o app nao guarda token. Binario de projeto (`node_modules/.bin`) nunca roda sem confianca.
- **Pasta ilegivel != vazia**: scan com raiz ilegivel ou com encolhimento suspeito nao substitui o inventario.
- **O banco e so indice**: apagar `~/Library/Application Support/SkillManager/skills.db` nunca perde skill nem lock.
  Backups ficam em `backups/` (lock), `tool-configs/` (configs principais) e `backups-state/` (decisoes do app).
  Configs de backup voltam em **Historico e backups** -> **Restaurar a ultima...**, com diff e tudo-ou-nada.

## `skillctl` (linha de comando, somente leitura)

```sh
swift run skillctl doctor [--baseline N]   # lancadores do skills, integridade do lock, drift, raizes, inventario
swift run skillctl plan                    # simula o reparo de atalhos quebrados (nao aplica)
swift run skillctl outdated                # skills do lock com versao nova no GitHub
swift run skillctl state-backup            # salva as decisoes do app (aprovacoes, regras, temas) em JSON
swift run skillctl state-restore [arquivo] # importa um snapshot de decisoes (so o que falta)
```

`doctor` nao abre o banco do app. `outdated` sai com 0 (tudo em dia), 3 (ha desatualizadas) ou 4 (alguma sem resposta).

## Documentacao

`CLAUDE.md` (invariantes), `docs/STATUS.md` (estado por item), `docs/REPORT-2026-10-14.md` (revisoes e pendencias),
`docs/research.md` (fatos verificados), `docs/tool-skill-configs.md` (config por ferramenta), `CHANGELOG.md`.

## Licenca

GPL v2 (GNU General Public License, versao 2). Texto completo em `LICENSE`.
