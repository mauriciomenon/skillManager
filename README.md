# Skill Manager

App para macOS que mostra e organiza as **skills** de agentes de código (Claude Code, Codex, Gemini CLI, opencode e muitas
outras) num lugar só. Ele lê o que já existe no disco — a pasta global `~/.agents/skills` do CLI `skills`
(`npx skills`), as pastas de cada ferramenta do catálogo (cerca de 80) e os plugins do Claude — e ajuda a ligar, desligar, tirar e consertar sem
apagar nada que não dê para devolver.

O app **delega, não possui**: instalar, atualizar e desinstalar é sempre o CLI `skills`; o app só cria e remove atalhos
(symlinks), edita a config das ferramentas com backup e guarda o próprio índice num banco SQLite que pode ser apagado sem
perder nenhuma skill.

Requisitos: macOS 14 ou mais novo. Para empacotar a partir do código: Swift 6 (Xcode ou Command Line Tools).

## Instalar

**Pelo zip da release:** baixe `SkillManager.zip` da página de releases do repositório, descompacte e arraste
`SkillManager.app` para `Aplicativos`. A assinatura é ad-hoc (sem notarização): na primeira vez, clique com o botão direito
no app → **Abrir** e confirme.

**Pelo código:**

```sh
scripts/package_app.sh        # gera build/SkillManager.app (build release + ícone + assinatura ad-hoc)
open build/SkillManager.app
```

Para desenvolver: `swift build` e `swift test`.

## As duas interfaces

O mesmo app tem duas janelas que mostram o mesmo estado:

- **Clássica** (janela "Skill Manager", 3 colunas): barra lateral com filtros, ferramentas, projetos e visões salvas; lista
  de skills no meio; painel da skill à direita.
- **Nova** (menu **Skills → Abrir a interface nova…**, ⇧⌘C): abas **Skills**, **Saúde**, **Ferramentas**, **Plugins**,
  **Recuperação**, **Atualizações**, **Pastas e projetos**, **Inventário**, **Histórico e backups** e **Editor**.
  Para abri-la sempre: **Skills → Abrir a interface nova ao iniciar**.

Atalhos do menu **Skills**: **Reescanear** (⌘R), **Grade skills × ferramentas…** (⇧⌘T), **Ver log** (⇧⌘L),
**Gráficos de evolução** (⇧⌘G), **Plugins do Claude…**, **Exportar a lista inteira** (TXT/CSV/XLS/JSON),
**Exportar decisões (outra máquina)…** e **Importar decisões…**.

## Fluxos principais

### Grade skills × ferramentas (3 estados)

**Skills → Grade skills × ferramentas…** abre uma grade com uma linha por skill e uma coluna por ferramenta. Cada clique
numa célula passa pelos estados **ligada → desligada na config → removida → ligada**: desligar vem sempre antes de
remover. A legenda mostra **ligada**, **desligada na config**, **fora da restrição** e **não vê**; as marcações pendentes
aparecem como **ligar**, **desligar** e **remover**.

- Seleção: clique no nome da skill ou no nome inclinado da ferramenta; ⌘ soma, ⇧ estende. A barra de seleção oferece
  **Ligar**, **Desligar na config**, **Remover**, **Voltar ao atual** e **Limpar seleção** para o lote inteiro
  (também no clique direito).
- **Só marca; nada muda até “Aplicar”.** O botão **Aplicar (N)** grava a config, tira o que foi marcado para remover e abre
  uma proposta para os atalhos novos. **Limpar marcações** descarta tudo.
- Rodapé: **Exibir** **Todas as ferramentas** / **Só favoritas**, **Favoritas…** (só muda o que a grade mostra) e
  **Exportar** (TXT/CSV/XLS/JSON das linhas e colunas mostradas).
- O que a grade recusa (protegida, fora da restrição, plugin, ferramenta que lê a pasta global direto, skill de projeto)
  aparece em **Não dá: …**.
- A linha acima da grade diz a pasta da ferramenta sob o mouse e o que cada ação faz nela.
- A grade acompanha a lista do app: um rescan ou um "desligar" feito em outra janela aparece nela; marcação que já foi
  cumprida sai sozinha.

### Desligar na config de cada ferramenta

Desligar mantém a skill no disco e só avisa a ferramenta para não carregá-la. O app sabe editar a config de 14 ferramentas:

| Ferramenta | Arquivo (no HOME) | Chave |
|---|---|---|
| Claude Code | `.claude/settings.json` | `skillOverrides` (e `enabledPlugins` para plugins inteiros) |
| Codex | `.codex/config.toml` | `[[skills.config]]` com `path` e `enabled = false` |
| Gemini CLI | `.gemini/settings.json` | `skills.disabled` |
| Qwen Code | `.qwen/settings.json` | `skills.disabled` |
| Droid (Factory) | `.factory/settings.json` | `disabledSkills` |
| Copilot CLI | `.copilot/settings.json` | `disabledSkills` (`ignoredSkillsLocations` é só lido) |
| Crush | `.config/crush/crush.json` | `options.disabled_skills` |
| OpenCode | `.config/opencode/opencode.json` | `permission.skill.<nome> = "deny"` |
| Kilo Code | `.config/kilo/kilo.jsonc` | `permission.skill.<nome> = "deny"` |
| Hermes | `.hermes/config.yaml` | `skills.disabled` |
| oh-my-pi | `.omp/agent/config.yml` | `skills.ignoredSkills` |
| Mistral Vibe | `.vibe/config.toml` | `disabled_skills` |
| pi | `.pi/agent/settings.json` | `skills` com `-<caminho>` |
| OpenClaw | `.openclaw/openclaw.json` | `skills.entries.<nome>.enabled = false` |

Quase todas também têm config **por projeto** (num projeto aprovado): no detalhe da skill na aba **Skills**,
**Desligar no <ferramenta> neste projeto** / **Religar no <ferramenta> neste projeto**.

**Sem interruptor por skill** (o app não edita; a saída é **Remover** o atalho na grade ou em **Tirar de ferramentas…**):
Cline (desliga gravando no próprio SKILL.md, que é compartilhado), VS Code (Copilot Chat), Junie, OpenHands e Augment (só pela
interface deles), Zed e Kiro (só bloqueio parcial ou lista de permitidas), Tabnine CLI (caminho da config não documentado),
Cursor, Windsurf/Devin CLI, Roo, Kimi, Goose, Continue, Amp, Warp, Rovo Dev, Auggie CLI e Grok Build (não existe).
Detalhes e fontes: `docs/tool-skill-configs.md`.

No detalhe da skill: **Desligar só no <ferramenta>** / **Religar no <ferramenta>**. A edição é textual mínima: só as linhas da
chave mudam; ordem, recuo, comentários e strings de várias linhas ficam. Arquivo em forma que o app não entende inteiro é
**recusado** ("Formato inesperado …: nada foi alterado. Edite à mão.").

### Lixo do app e Devolver

Pasta real tirada de uma ferramenta (cópia idêntica, pasta própria) vai para o **lixo do app** em
`~/Library/Application Support/SkillManager/trash/`, não para a Lixeira do macOS. Cada movimento entra no diário
`trash/journal.jsonl`, fora do banco. Na aba **Recuperação**, **Lixo do app: N pasta(s)** lista o que está lá com
**Devolver** (volta só se o lugar de origem estiver livre; nunca sobrescreve) e **Mostrar no Finder**.
**Desfazer último** (na barra de estado, nas duas interfaces) volta a última leva inteira: atalhos, pastas do lixo e o que ela
desligou na config.

### Aba Atualizações

**Verificar no GitHub** compara cada skill do lock do `skills` com o repositório de origem (sem login, só quando você pede).
Cada linha diz **nova versão**, **em dia** ou **sem resposta**; **Atualizar…** numa skill ou
**Atualizar todas as desatualizadas (N)…** roda `skills update` pelo CLI, mostrando o comando antes. Enquanto o CLI roda os
botões ficam travados. Se o lock não estiver íntegro, nada é consultado.
Depois de `skills update` (e de `skills add`), o app confere se cada skill atingida continua no lock e na pasta global com
um SKILL.md legível e cabeçalho válido. As que sumiram ou quebraram aparecem no relatório do comando e na barra de estado
("N skill(s) sumiram depois do update: …"); o texto de antes está no **Arquivo da skill**.

### Arquivo da skill

Antes de cada `skills update` ou `skills remove`, o app grava para cada skill atingida um JSON pequeno em
`~/Library/Application Support/SkillManager/skill-archive/<nome>/<data ISO>.json`: nome, descrição, pasta, a entrada do lock
(source, sourceUrl, skillPath, skillFolderHash), o hash da pasta e o **texto do SKILL.md** (até 256 KB; acima disso, só os
metadados). Só o SKILL.md, nunca os outros arquivos. Se gravar falhar, o comando não roda. No detalhe da skill (aba
**Skills**), a seção **Arquivo da skill** lista as versões guardadas com **Copiar SKILL.md** e **Mostrar no Finder**.

### Cópia → atalho

Cópias idênticas de uma skill da pasta global espalhadas pelas pastas das ferramentas podem virar atalho:
**Trocar por atalho…** na barra de cópias idênticas da aba **Saúde** (todas) ou **Trocar cópias por atalho…** no detalhe
da skill na aba **Skills**; a folha confirma com **Trocar por atalho**. A cópia vai para o lixo do app (só se
o conteúdo ainda for idêntico, conferido por hash) e no lugar fica um atalho para `~/.agents/skills/<nome>`. Desfazer
devolve a cópia. O caminho inverso (atalho → cópia) não existe de propósito: duplicaria a pasta global.

### Projetos

Projetos só entram quando você aprova: aba **Pastas e projetos** → **Adicionar projeto…** (ou **Aprovar projeto** numa
pasta encontrada). O app nunca varre o HOME. Depois disso, a seção **Projetos** da barra lateral filtra as skills do projeto,
e o detalhe da skill oferece **Ligar neste projeto…** e **Tirar deste projeto…** (só atalhos para skills da pasta global).

### Outros

- **Ferramentas desta skill…**: liga/desliga o atalho de uma skill em cada ferramenta, com plano e aprovação.
- **Tirar de ferramentas…**: tira as skills selecionadas de várias ferramentas numa leva só.
- **Restringir a ferramentas…**: regra "só estas ferramentas"; exposição fora dela vira alerta **Fora da regra**.
- **Proteger**: nenhuma ação tira a skill de ferramenta nem a desinstala.
- **Instalar skill…** e **Desinstalar de todas as ferramentas…**: pelo CLI `skills`.
- Aba **Editor**: o SKILL.md inteiro, com validação do cabeçalho antes de salvar.
- **Exportar prompt para IA** (clique direito na linha da skill, nas duas interfaces): **Melhorar a skill…**,
  **Corrigir a skill…** (com os avisos do app) e **Apagar a skill…** (pede à IA para avaliar dependências, duplicatas e
  ferramentas e dar os passos seguros, sem apagar nada). O prompt em Markdown traz nome, caminhos, origem, ferramentas,
  avisos e o SKILL.md (até 64 KB); vai para a área de transferência e, se quiser, para um `.md` (**Salvar .md…**).
  O app nunca envia o texto a lugar nenhum.

## Modelo de segurança

- **Backup antes de qualquer escrita em arquivo de terceiros** (lock do `skills`, configs das ferramentas, SKILL.md):
  `Backup.safeEdit` tira um snapshot com nome ISO e manifesto de hash, recusa se o arquivo mudou durante a edição, grava
  de forma atômica e devolve as permissões originais. Arquivo novo nasce com `Backup.createNew` (atômico, sem sobrescrever).
- **Recusa em vez de gravar errado**: config que o leitor não entende por inteiro, lock que não está íntegro, cópia que
  deixou de ser idêntica, lugar de origem ocupado, pasta que virou a pasta global — o app para e diz por quê.
- **Só atalhos**: expor, consertar e remover mexem apenas em symlinks, com plano → aprovação → aplicação revalidada e desfazer.
  Pasta real só sai para o lixo do app, com diário.
- **Lock do `skills`**: tratado como entrada não confiável; integridade conferida antes e depois de cada comando do CLI;
  backup validado e restauração automática se o CLI o destruir.
- **Ambiente do CLI**: o `skills` roda só com HOME, idioma e as pastas das ferramentas. Nunca recebe proxy, agente SSH
  nem certificados. Token do GitHub: desligado por padrão (Skills > "Repassar GITHUB_TOKEN do ambiente ao CLI skills",
  só para repositório privado); o app não guarda token. Binário de projeto (`node_modules/.bin`) nunca roda sem confiança.
- **Pasta ilegível ≠ vazia**: scan com raiz ilegível ou com encolhimento suspeito não substitui o inventário.
- **O banco é só índice**: apagar `~/Library/Application Support/SkillManager/skills.db` nunca perde skill nem lock.
  Backups ficam em `backups/` (lock), `tool-configs/` (configs principais) e `backups-state/` (decisões do app).
  Configs de backup voltam em **Histórico e backups** → **Restaurar a última…**, com diff e tudo-ou-nada.

## `skillctl` (linha de comando, somente leitura)

```sh
swift run skillctl doctor [--baseline N]   # lançadores do skills, integridade do lock, drift, raízes, inventário
swift run skillctl plan                    # simula o reparo de atalhos quebrados (não aplica)
swift run skillctl outdated                # skills do lock com versão nova no GitHub
swift run skillctl state-backup            # salva as decisões do app (aprovações, regras, temas) em JSON
swift run skillctl state-restore [arquivo] # importa um snapshot de decisões (só o que falta)
```

`doctor` não abre o banco do app. `outdated` sai com 0 (tudo em dia), 3 (há desatualizadas) ou 4 (alguma sem resposta).

## Documentação

`CLAUDE.md` (invariantes), `docs/STATUS.md` (estado por item), `docs/REPORT-2026-10-14.md` (revisões e pendências),
`docs/research.md` (fatos verificados), `docs/tool-skill-configs.md` (config por ferramenta), `CHANGELOG.md`.

## Licença

GPL v2 (GNU General Public License, versão 2). Texto completo em `LICENSE`.
