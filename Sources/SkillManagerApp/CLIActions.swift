import SwiftUI
import SkillCore

/// Um comando do CLI `skills` pronto para o usuario aprovar: o comando EXATO, quem o executa e o que ele pode fazer.
struct CLIPlan: Identifiable {
    let id = UUID()
    let title: String
    let consequence: String
    let command: SkillsCommands.Command
    let launcher: SkillsLauncher?
    let skew: [String: [String]]
    /// Versoes DIFERENTES da pasta global que o comando apagaria em ferramentas com pasta propria (`CLIOverwrite`).
    var atRisk: [CLIOverwrite.AtRisk] = []
    var riskError: String?
    var riskNames: [String] = []   // as skills conferidas: o `runCLI` confere de novo antes de guardar
    var commandLine: String { ((launcher?.argv ?? ["skills"]) + command.argv).joined(separator: " ") }
}

struct CLIReport: Identifiable {
    let id = UUID()
    let title: String
    let report: GuardedRun.Report?
    let error: String?
}

extension Model {
    /// Descobre os lancadores FORA da main (cada `--version` roda o binario, com timeout).
    func discoverLaunchers() async {
        launchers = await Task.detached(priority: .utility) { SkillsCLI.discover() }.value
    }

    /// Binario instalado, confiavel e com versao conhecida; sem ele, o runner (npx/bunx/pnpm dlx) so com confirmacao explicita.
    var installedLauncher: SkillsLauncher? { SkillsCLI.choose(launchers) }
    var runnerLauncher: SkillsLauncher? { launchers.first { $0.downloadsCode && $0.trusted } }

    /// So a skill GLOBAL pura que esta no deposito e alvo valido de `skills update/remove -g`: o CLI age pelo NOME no deposito, entao uma
    /// selecao de plugin, de copia de projeto ou de skill perdida com o mesmo nome removeria a skill errada.
    static func cliTargets(_ items: [CatalogItem]) -> [CatalogItem] { items.filter { $0.kind == .pure && $0.inDepot && !$0.broken } }

    func proposeCLI(_ title: String, consequence: String, risk: Result<[CLIOverwrite.AtRisk], any Error>? = nil, riskNames: [String] = [], _ build: () throws -> SkillsCommands.Command) {
        guard !running else { note("NADA foi feito: já há um comando do `skills` em execução; aguarde terminar e tente de novo"); return }   // dois comandos no mesmo lock = corrida
        do {
            let cmd = try build()
            cliReport = nil   // relatorio de um comando ANTERIOR nunca aparece no lugar deste plano (ele fica no Historico)
            var plan = CLIPlan(title: title, consequence: consequence, command: cmd, launcher: installedLauncher ?? runnerLauncher, skew: SkillsCLI.versionSkew(launchers))
            plan.riskNames = riskNames
            switch risk {
            case .success(let r): plan.atRisk = r
            case .failure(let e): plan.riskError = "\(e)"
            case nil: break
            }
            cliPlan = plan
        } catch { status = "comando recusado: \(error)" }
    }

    /// `items` vazio = "todas do lock" (so o menu pede isso). Itens dados sem nenhum alvo valido = RECUSA: antes caia em "atualizar
    /// todas", entao o botao de UMA skill sem origem propunha atualizar o lock inteiro.
    func updateSkills(_ items: [CatalogItem]) {
        let names = Self.cliTargets(items).filter { $0.origin != nil }.map(\.dir)
        if !items.isEmpty && names.isEmpty { note("nada a atualizar pelo CLI: só skills da pasta global com entrada no lock"); return }
        let skipped = items.count - names.count
        if !items.isEmpty && skipped > 0 { note("\(skipped) skill(s) ficaram de fora (sem entrada no lock ou fora da pasta global)") }
        let lock = LockFile.standard()
        Task {
            // O `skills update` reinstala em TODA ferramenta detectada e apaga a pasta real que estiver la (CLIOverwrite). Disco fora da main.
            let checked = await Task.detached(priority: .userInitiated) { () -> (names: [String], risk: Result<[CLIOverwrite.AtRisk], any Error>) in
                do {
                    let all = names.isEmpty ? Array(try lock.entries().keys) : names
                    return (all, Result { try CLIOverwrite.atRisk(names: all, depot: lock.skillsDir) })
                } catch { return ([], .failure(error)) }
            }.value
            proposeCLI(names.isEmpty ? "Atualizar todas as skills do lock" : "Atualizar \(names.count) skill(s): \(names.joined(separator: ", "))",
                       consequence: "Baixa a versão mais nova do repositório de origem e troca a pasta na pasta global. Só skills com entrada no lock podem ser atualizadas.",
                       risk: checked.risk, riskNames: checked.names) { try SkillsCommands.update(names: names) }
        }
    }

    func removeSkills(_ items: [CatalogItem]) {
        let blocked = items.filter(\.isProtected)
        if !blocked.isEmpty { status = "\(blocked.count) protegida(s) ficaram de fora: \(blocked.map(\.name).joined(separator: ", "))" }
        let names = Self.cliTargets(items.filter { !$0.isProtected }).map(\.dir)
        guard !names.isEmpty else { status = "nada a desinstalar pelo npx skills: só skills instaladas na pasta global (~/.agents/skills)"; return }
        proposeCLI("Desinstalar \(names.count) skill(s) de TODAS as ferramentas", consequence: "O npx skills apaga a skill de ~/.agents/skills e do registro (lock): ela some de todas as ferramentas ao mesmo tempo. Os atalhos que sobrarem nas ferramentas ficam quebrados (o app propõe removê-los depois). Para tirar de UMA ferramenta só, use a página dela na barra lateral.") { try SkillsCommands.remove(names: names) }
    }

    func installSkill(source: String) {
        installing = false
        let base = "Baixa o repositório e instala na pasta global, com links para as ferramentas. Código de terceiros: confira a origem."
        let manual = " ATENÇÃO: se uma ferramenta com pasta própria (Claude, Kiro, Roo, Windsurf...) já tiver uma skill de mesmo nome e conteúdo diferente, o `skills` a substitui sem backup; se tiver versão sua para guardar, copie-a antes."
        // `add` instala TUDO o que o repositorio tem: lista os nomes antes (`add --list`, sem instalar) e confere o que seria substituido.
        guard let launcher = installedLauncher, !launcher.downloadsCode else {
            proposeCLI("Instalar \(source)", consequence: base + " Não deu para listar o repositório antes (sem `skills` instalado)." + manual) { try SkillsCommands.add(source: source) }
            return
        }
        note("listando as skills de \(source)…")
        Task {
            let checked = await Task.detached(priority: .userInitiated) { () -> (names: [String], risk: Result<[CLIOverwrite.AtRisk], any Error>?, why: String?) in
                do {
                    let l = try await SkillsCLI.listRepoSkills(source: source, launcher: launcher)
                    // lista incompleta (linha nao reconhecida) = nao verificada: nao se trata "nao apareceu" como "nao existe"
                    guard l.complete else { return ([], nil, l.names.isEmpty ? "a listagem não trouxe nenhum nome" : "a listagem tem linhas que o app não entendeu") }
                    return (l.names, Result { try CLIOverwrite.atRisk(names: l.names, depot: LockFile.standard().skillsDir) }, nil)
                } catch { return ([], nil, "\(error)") }
            }.value
            // Conferido = instalado: o comando leva `--skill` com SO os nomes listados, entao um nome novo no repositorio, entre a
            // listagem e o comando, nao entra sem ninguem ter conferido.
            let consequence = checked.why.map { base + " Não deu para conferir o que seria substituído (\($0))." + manual }
                ?? base + " Instala só as \(checked.names.count) skill(s) listadas e conferidas: \(checked.names.prefix(8).joined(separator: ", "))\(checked.names.count > 8 ? "…" : "")."
            proposeCLI("Instalar \(source)", consequence: consequence, risk: checked.risk, riskNames: checked.names) { try SkillsCommands.add(source: source, only: checked.names) }
        }
    }

    /// Executa pelo `GuardedRun`: confere o lock antes, guarda backup validado, roda, confere depois e restaura sozinho se o lock for destruido.
    func runCLI(_ plan: CLIPlan, allowDownloading: Bool, keepVersions: Bool = false) {
        guard !running else { status = "já há um comando do `skills` em execução"; cliPlan = nil; return }
        guard let l = plan.launcher, let db = databaseForCLI else { status = "nenhum lançador do `skills` encontrado"; cliPlan = nil; return }
        cliPlan = nil; running = true; status = "executando skills…"
        Task {
            defer { running = false }
            var moved: [CLIOverwrite.Moved] = []
            // O `skills update` so reinstala quem tem atualizacao: o que ele nao substituiu volta ao lugar (comando rodou ou nao).
            func giveBack() async -> String {
                guard !moved.isEmpty else { return "" }
                let m = moved; moved = []
                let g = await Task.detached(priority: .userInitiated) { CLIOverwrite.giveBack(m) }.value
                await logSafely("info", "versões guardadas antes do skills: \(g.back.count) devolvida(s) (o comando não as substituiu), \(g.stayed.count) ficaram no lixo, \(g.failed.count) não devolvidas")
                // diario SO do que de fato ficou fora do lugar (o devolvido nao pode esconder uma retirada futura feita por outro app)
                let out = Set(g.stayed + g.failed)
                do { try await db.recordKept(m.filter { out.contains($0.from) }.map { ($0.from, $0.dest.path) }) }
                catch { await logSafely("error", "guardadas no lixo, mas o diario nao gravou: \(error)") }
                var s = ""
                if !g.stayed.isEmpty { s += " — \(g.stayed.count) versão(ões) diferente(s) guardada(s) no lixo do app (aba Recuperação)" }
                if !g.back.isEmpty { s += " — \(g.back.count) devolvida(s) ao lugar (o comando não as substituiu)" }
                if !g.failed.isEmpty { s += " — \(g.failed.count) não voltaram sozinhas: estão no lixo do app (Recuperação, Devolver)" }
                return s
            }
            do {
                // antes do comando: as versoes diferentes vao para o lixo do app (revalidadas); falhou = o comando NAO roda
                // A conferencia vale SEMPRE (mesmo com nada a guardar ou com o guardar desligado): pasta real que apareceu depois de a
                // folha abrir o usuario nao viu, entao o comando nao roda (Gemini, 19/10).
                let risk = plan.atRisk, names = plan.riskNames, depot = LockFile.standard().skillsDir, wantKeep = keepVersions
                moved = try await Task.detached(priority: .userInitiated) {
                    if !names.isEmpty, let n = try CLIOverwrite.appearedSince(risk, names: names, depot: depot).first { throw CLIOverwrite.Changed(path: n.path) }
                    return wantKeep && !risk.isEmpty ? try CLIOverwrite.keep(risk, depot: depot) : []
                }.value
                if !moved.isEmpty { await logSafely("info", "\(moved.count) versão(ões) diferente(s) guardada(s) no lixo do app antes do skills: \(risk.map(\.path).joined(separator: ", "))") }
                let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
                // token do GitHub do ambiente: so se o usuario ligou em Skills > "Repassar GITHUB_TOKEN ao CLI" (padrao desligado)
                let r = try await db.runSkills(plan.command, launcher: l, allowDownloading: allowDownloading, lock: .standard(), backup: backup, archive: StateBackup.skillArchive,
                                               forwardGitHubToken: UserDefaults.standard.bool(forKey: "cli.forwardGitHubToken"))
                cliReport = CLIReport(title: plan.title, report: r, error: nil)
                status = r.restored ? "lock destruído e restaurado automaticamente" : r.suspect ? "lock suspeito depois do comando" : r.output.succeeded ? "comando concluído" : r.output.timedOut ? "comando parado: tempo esgotado" : "comando saiu com \(r.output.exit)"
                if !r.missingAfter.isEmpty { status += " — \(r.missingAfter.count) skill(s) sumiram depois do \(plan.command.argv.first ?? "comando"): \(r.missingAfter.map(\.name).joined(separator: ", ")) (veja Arquivo da skill)" }
                status += await giveBack()
                if let h = r.historyError { status += " — histórico não gravado: \(h)" }
                if let e = r.restoreError { status = "LOCK DESTRUÍDO e a restauração automática FALHOU (\(e)); backup de antes: \(r.backup?.path ?? "?")" }
                await rescanAfterAction()
            } catch {
                cliReport = CLIReport(title: plan.title, report: nil, error: Self.explain(error))
                status = "comando não executado" + (await giveBack())
            }
        }
    }

    static func explain(_ e: Error) -> String {
        guard let r = e as? GuardedRun.Refused else { return "\(e)" }
        switch r {
        // encolhido depois de uma remocao DE PROPOSITO: o certo e aceitar a nova contagem, nao "restaurar" (caca de 15/10)
        case .lockNotOk(.shrunk(let a, let b)): return "O lock caiu de \(a) para \(b) entradas. Se foi você (desinstalou), aceite a nova contagem em “Revisar…” na barra de baixo e rode de novo; se não foi, restaure o lock na aba Histórico e backups."
        case .lockNotOk(let i): return "O lock do npx skills não está íntegro (\(i)). Por segurança o app não executa nada: rodar o CLI agora poderia piorar. Restaure o lock primeiro."
        case .launcherNeedsConfirmation(let c): return "Este lançador baixa código da rede e exige confirmação explícita: \(c)"
        case .launcherNotTrusted(let p): return "O executável não é confiável (dono estranho ou gravável por outros): \(p)"
        case .lockChangedDuringPrecheck: return "O lock mudou durante a checagem (outro processo escrevendo). Tente de novo."
        }
    }
}

// MARK: Aprovacao do comando
struct CLIPlanSheet: View {
    let model: Model
    let plan: CLIPlan
    @State private var allowDownload = false
    @State private var keepVersions = true
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    private var needsDownloadConfirm: Bool { plan.launcher?.downloadsCode == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plan.title).font(.title3.weight(.semibold))
            Text(plan.consequence).font(.callout).foregroundStyle(skin.muted)
            VStack(alignment: .leading, spacing: 4) {
                Text("COMANDO").font(.caption.weight(.semibold)).foregroundStyle(skin.muted).tracking(0.6)
                Text(plan.commandLine).font(.callout.monospaced()).textSelection(.enabled).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
                if let l = plan.launcher {
                    Text("Executado por: \(l.origin)\(l.version.map { " v\($0)" } ?? "")").font(.caption).foregroundStyle(skin.muted)
                } else {
                    Text("Nenhum lançador do `skills` encontrado nesta máquina.").font(.caption).foregroundStyle(skin.bad)
                }
            }
            if !plan.skew.isEmpty {
                Text("Atenção: há versões diferentes do CLI instaladas (\(plan.skew.map { "\($0.key): \($0.value.joined(separator: ", "))" }.joined(separator: " · "))). Quem escreve o lock importa.")
                    .font(.caption).foregroundStyle(skin.warn)
            }
            if !plan.atRisk.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("O `skills` vai apagar \(plan.atRisk.count) versão(ões) diferente(s) da pasta global e pôr um atalho no lugar:", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(skin.warn).fixedSize(horizontal: false, vertical: true)
                    ForEach(plan.atRisk.prefix(6)) { r in
                        Text("• \(r.name) em \(r.tools.joined(separator: ", "))\(r.hash == nil ? " (ilegível)" : "")").font(.caption).textSelection(.enabled).help(r.path)
                    }
                    if plan.atRisk.count > 6 { Text("e mais \(plan.atRisk.count - 6)").font(.caption).foregroundStyle(skin.muted) }
                    Toggle(isOn: $keepVersions) { Text("Guardar antes no lixo do app (dá para recuperar em Recuperação)").font(.callout) }
                }
            }
            if let e = plan.riskError {
                Text("Não deu para conferir se o `skills` vai apagar versões em outras ferramentas, então o comando ficou desligado: \(e)").font(.caption).foregroundStyle(skin.warn)
            }
            if needsDownloadConfirm {
                Toggle(isOn: $allowDownload) { Text("Permitir baixar e executar código da rede (\(plan.launcher?.origin ?? "runner")). \(plan.launcher?.note ?? "")").font(.callout) }
            }
            Text("O app confere o lock antes e depois, guarda um backup validado e restaura sozinho se o lock for destruído.").font(.caption).foregroundStyle(skin.muted)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Executar") { model.runCLI(plan, allowDownloading: allowDownload, keepVersions: keepVersions); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(plan.launcher == nil || plan.riskError != nil || (needsDownloadConfirm && !allowDownload))
            }
        }
        .padding(20).frame(width: 560).modifier(Themed(skin: skin))
    }
}

// MARK: Relatorio
struct CLIReportSheet: View {
    let report: CLIReport
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(report.title).font(.title3.weight(.semibold))
            if let e = report.error {
                Label(e, systemImage: "xmark.octagon.fill").foregroundStyle(skin.bad).fixedSize(horizontal: false, vertical: true)
            } else if let r = report.report {
                let ok = r.output.succeeded && !r.suspect && r.missingAfter.isEmpty
                Label(r.restored ? "O lock foi destruído e o app o restaurou do backup" : r.suspect ? "O lock ficou suspeito: revise antes de rodar de novo" : r.output.succeeded ? "Concluído" : "O comando saiu com código \(r.output.exit)\(r.output.timedOut ? " (tempo esgotado)" : "")",
                      systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok ? skin.ok : skin.warn)
                if let e = r.restoreError {
                    Label("O lock foi destruído e a restauração automática FALHOU: \(e). Backup de antes: \(r.backup?.path ?? "?")", systemImage: "xmark.octagon.fill")
                        .foregroundStyle(skin.bad).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Text("Lock: \(r.before) entradas antes · depois: \(String(describing: r.after.integrity))").font(.caption).foregroundStyle(skin.muted)
                if let b = r.backup { Text("Backup de antes: \(b.path)").font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled) }
                if !r.missingAfter.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("\(r.missingAfter.count) skill(s) sumiram ou quebraram depois do comando", systemImage: "exclamationmark.triangle.fill").foregroundStyle(skin.bad)
                        ForEach(r.missingAfter, id: \.name) { m in Text("• \(m.name): \(m.reason)").font(.caption).textSelection(.enabled) }
                        Text("O texto de antes está no Arquivo da skill (detalhe da skill na aba Skills): Copiar SKILL.md.").font(.caption).foregroundStyle(skin.muted)
                    }
                }
                if !r.archived.isEmpty { Text("Arquivo da skill: \(r.archived.count) registro(s) com o SKILL.md de antes em \(StateBackup.skillArchive.path)").font(.caption).foregroundStyle(skin.muted).textSelection(.enabled) }
                ScrollView {
                    Text(([r.output.stdout, r.output.stderr].filter { !$0.isEmpty }.joined(separator: "\n")).isEmpty ? "(sem saída)" : [r.output.stdout, r.output.stderr].filter { !$0.isEmpty }.joined(separator: "\n"))
                        .font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 200).padding(8).background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
                if r.output.truncated { Text("Saída truncada.").font(.caption).foregroundStyle(skin.warn) }
            }
            HStack { Spacer(); Button("Fechar") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 600).modifier(Themed(skin: skin))
    }
}

// MARK: Diff da reconstrucao do lock (ciclo E): o usuario escolhe entrada por entrada; o que diverge do hash vem desmarcado
struct RebuildSheet: View {
    let model: Model
    let plan: LockRebuildPlan
    @State private var picked: Set<String>
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    init(model: Model, plan: LockRebuildPlan) {
        self.model = model; self.plan = plan
        _picked = State(initialValue: Set(plan.add.filter { $0.hash != .differs }.map(\.name)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plan.base == .create ? "Recriar o lock" : "Reconstruir o lock").font(.title3.weight(.semibold))
            Text(plan.base == .create ? "O arquivo do lock não existe. Será criado só com as entradas marcadas." : "O lock tem \(plan.existing) entrada(s). Serão acrescentadas só as marcadas; nenhuma existente muda. Backup antes de gravar.")
                .font(.callout).foregroundStyle(skin.muted)
            HStack {
                Button("Todas") { picked = Set(plan.add.map(\.name)) }
                Button("Nenhuma") { picked = [] }
                Button("Inverter") { picked = Set(plan.add.map(\.name)).subtracting(picked) }
                Spacer()
                Text("\(picked.count) de \(plan.add.count)").font(.caption).foregroundStyle(skin.muted)
            }.controlSize(.small)
            List(plan.add, id: \.name) { i in
                Toggle(isOn: Binding(get: { picked.contains(i.name) }, set: { if $0 { picked.insert(i.name) } else { picked.remove(i.name) } })) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack { Text(i.name).font(.callout.weight(.medium)); Spacer(); hashBadge(i.hash) }
                        Text(i.source ?? "sem origem na evidência").font(.caption).foregroundStyle(skin.muted)
                    }
                }
            }.frame(height: 240).scrollContentBackground(.hidden)
            if !plan.skipped.isEmpty {
                Text("Não entram (\(plan.skipped.count)): " + plan.skipped.sorted { $0.key < $1.key }.map { "\($0.key) — \($0.value)" }.joined(separator: "; "))
                    .font(.caption).foregroundStyle(skin.warn).lineLimit(3)
            }
            Text("“Pasta mudou” = o conteúdo atual não bate com o hash que o lock registrou (a skill foi editada ou é outra versão). Vem desmarcado.").font(.caption).foregroundStyle(skin.muted)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Gravar \(picked.count)") { model.applyRebuild(plan, names: picked); dismiss() }.keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
            }
        }
        .padding(20).frame(width: 600).modifier(Themed(skin: skin))
    }

    private func hashBadge(_ h: LockRebuildPlan.HashStatus) -> some View {
        let (t, c, i): (String, Color, String) = switch h {
        case .matches: ("hash confere", skin.ok, "checkmark.seal.fill")
        case .differs: ("pasta mudou", skin.warn, "exclamationmark.triangle.fill")
        case .unknown: ("hash desconhecido", skin.muted, "questionmark.circle")
        }
        return Label(t, systemImage: i).font(.caption).foregroundStyle(c)
    }
}

struct InstallSheet: View {
    let model: Model
    @State private var source = ""
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Instalar skill").font(.title3.weight(.semibold))
            Text("Repositório no formato dono/repositório (ex.: obra/superpowers). O comando é mostrado antes de executar.").font(.caption).foregroundStyle(skin.muted)
            TextField("dono/repositório", text: $source).textFieldStyle(.roundedBorder).onSubmit(go)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Continuar", action: go).keyboardShortcut(.defaultAction).disabled(source.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 440).modifier(Themed(skin: skin))
    }
    private func go() {
        let s = source.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }   // Enter no campo vazio (onSubmit) pulava o botao desabilitado e rodava com origem ""
        model.installSkill(source: s); dismiss()
    }
}
