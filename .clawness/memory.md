# Memory

## Always
- Lock do npx skills = entrada NAO confiavel; erro de leitura/validacao nunca vira "vazio" (LockFile.swift).
- Toda chamada a modelo externo que falha e skill issue: tentar de novo variando o jeito (docs/external-models.md).
- Escrita em arquivo de terceiros so via Backup.safeEdit.

## Lessons
- pi roda so em PRIMEIRO plano (background sai mudo); cursor-agent so com --trust --mode ask; agy so com -p="prompt" (sem --effort se o id tem -high).
- opencode 2.0.27: ferramentas quebram (y.callback) com os plugins de ~/.config/opencode/plugins (gk-hooks.js/rtk.ts); com config limpa funciona. Usar -f.
- Foundation.Scanner colide com o tipo do core: o tipo se chama SkillScanner.
- Tabela nova de schema = migracao nova no fim de Database.migrations; NUNCA terminar migracao com comentario `--` (o runner cola `; COMMIT;` na mesma linha).
- sed do macOS nao entende \b; usar perl -pi -e. O guard bloqueia perl com `\(` na string: usar Edit.
- FileHandle.read(upToCount:) devolve nil no EOF (nao e erro).
- Revisor externo erra: verificar cada achado no codigo; consenso de 3+ revisores quase sempre e bug real (alias de root virando copy).
- Variavel local `kind` sombreia SkillScanner.kind(of:): nomear skillKind.
- `skills remove -a <tool>` APAGA pasta global + lock (sandbox, ToolRemoval.swift): nunca usar para "tirar de uma ferramenta".
- Codex/revisores criam AGENTS.md no repo mesmo em read-only: conferir `git status` e apagar (external-models.md).
- Em #expect nao usar `await`/`try` dentro de `&&`: separar em `let` antes (erro de compilacao confuso).
- Usuario nao quer jargao ("deposito", "candidatas", "slop"): texto de UI em portugues claro (pasta global, atalho, desinstalar).
- ~/.claude/plugins tem .trash, marketplaces e geracoes ~gN: so installed_plugins.json + .meta.json contam (ClaudePlugins.swift).
- ~/.claude/skills e symlink p/ ~/.agents/skills: tirar so do Claude = skillOverrides off (ToolConfig.setClaudeOff), nunca apagar.
- Usuario: NUNCA mexer na barra lateral esquerda; mudanca de layout so com desenho aprovado antes (AskUserQuestion+preview).
- skills update -g = add -g -y sem -a: recria atalho em TODAS as ferramentas (tool_exclusion trata).
- Grade grande (GridWindow): nada de botao com .help por celula nem pinnedViews em ScrollView 2D: travou a 100% CPU.
- Clique automatico (kimi-cu) nao dispara onTapGesture de Canvas; Button simples dispara.
- cursor_dispatch caiu (reconexao) e nao gravou nada: conferir git status antes de confiar no resultado.
- Medir memoria do app com 'footprint <pid>' (RSS do ps engana); grade 2D: LazyVStack so e lazy em ScrollView de 1 eixo.
- contextMenu da barra (toolMenu, ~70 ferramentas) e montado a cada selecao: nada de selectedItems/visible nele (lento).
- Usuario: tela nova = ABA/JANELA NOVA de teste; nunca substituir a existente sem ele aprovar depois de testar.
- Duas GUIs (decisao 13/10): trabalhar na NOVA (CentralWindow); classica so muda se algo a deixar incompativel.
- Tela: python3 -I .scratch/kcu.py batch (MCP do kimi-cu, sem roubar foco; captura+clique na MESMA sessao; rect ignorado: sips -c).
- codex exec em background: sempre < /dev/null (senao trava em "Reading additional input from stdin"); docs/external-models.md.
- Teste de tela isolado: env CFFIXED_USER_HOME=<dir> HOME=<dir> build/.../SkillManager (Foundation ignora so HOME).
- Credencial (proxy, SSH_AUTH_SOCK, chaves, tokens): NUNCA repassar/ler/usar sem o usuario pedir; nem por sugestao de agente.
