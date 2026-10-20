import Foundation

/// Uma forma de executar o CLI `skills` (vercel-labs/skills). O app NAO reimplementa instalar/atualizar/remover: delega a ele.
/// Pode haver varias formas na mesma maquina (binario do Homebrew, npm/bun/pnpm global, node_modules do projeto, npx/bunx/pnpm dlx)
/// e VERSOES DIFERENTES entre elas: um CLI antigo pode zerar um lock mais novo. Por isso toda execucao descobre e valida antes.
public struct SkillsLauncher: Sendable, Equatable {
    public enum Kind: String, Sendable { case projectLocal, installed, runnerNpx, runnerBunx, runnerPnpm }
    public let kind: Kind
    public let argv: [String]       // prefixo do comando; argumentos do `skills` vao depois. argv[0] e caminho absoluto.
    public let origin: String       // brew | bun | pnpm | npm | projeto | path | npx | bunx | pnpm
    public var version: String?     // so para binarios instalados (rodar --version nao baixa nada) ou lida de package.json
    public var note: String?
    /// Executavel com dono = usuario/root e SEM escrita de grupo/outros. Binario em pasta gravavel por terceiros pode ser sequestro.
    public var trusted: Bool = true

    /// Runners (npx/bunx/pnpm dlx) BAIXAM e executam codigo de rede na primeira vez: nunca sem confirmacao explicita do usuario.
    public var downloadsCode: Bool { kind == .runnerNpx || kind == .runnerBunx || kind == .runnerPnpm }
}

public enum SkillsCLI {
    /// Pastas procuradas alem do PATH (um app GUI herda um PATH minimo, sem Homebrew/bun/pnpm).
    static func searchDirs(env: [String: String], home: URL, includeSystem: Bool = true) -> [URL] {
        // So entradas ABSOLUTAS do PATH: "." ou "bin" seriam resolvidos contra o diretorio atual e executariam binario de repo nao confiavel.
        // E nunca `<projeto>/node_modules/.bin` (direnv, `npm exec`, app aberto pelo terminal): ali o binario e do PROJETO e virava
        // "instalado e confiavel", executado com --version e com GITHUB_TOKEN (caca de 15/10). Projeto so pelo caminho `projectLocal`.
        let fromPath = (env["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") && !$0.hasSuffix("/node_modules/.bin") && !$0.hasSuffix("/node_modules/.bin/") }
            .map { URL(fileURLWithPath: String($0)) }
        let names: [String] = (includeSystem ? ["/opt/homebrew/bin", "/usr/local/bin"] : []) + [".bun/bin", "Library/pnpm", ".local/bin", ".npm-global/bin", ".volta/bin"]
        let extra = names.map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : home.appendingPathComponent($0) }
        var seen = Set<String>()
        return (fromPath + extra).filter { seen.insert($0.path).inserted }
    }

    static func originOf(_ resolved: String) -> String {
        if resolved.contains("/Cellar/") || resolved.contains("/homebrew/") { return "brew" }
        if resolved.contains("/.bun/") { return "bun" }
        if resolved.contains("/pnpm") { return "pnpm" }
        if resolved.contains("/node_modules/") { return "npm" }
        return "path"
    }

    /// Executavel confiavel: dono = usuario atual ou root, e nem o arquivo (ja resolvido) nem a pasta aceitam escrita de grupo/outros.
    static func isTrusted(_ exe: URL) -> Bool {
        let real = exe.resolvingSymlinksInPath()
        return isTrustedPath(real) && isTrustedPath(real.deletingLastPathComponent())
    }

    /// Dono = usuario atual ou root e sem escrita de grupo/outros (arquivo OU pasta).
    static func isTrustedPath(_ u: URL) -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path),
              let owner = (a[.ownerAccountID] as? NSNumber)?.uint32Value, let perm = (a[.posixPermissions] as? NSNumber)?.intValue else { return false }
        return (owner == getuid() || owner == 0) && perm & 0o022 == 0
    }

    /// Descobre TODOS os lancadores (nao so o primeiro). `probe` devolve a versao de um binario instalado (injetavel em teste).
    /// Ordem de preferencia no retorno: projeto local > binarios instalados > runners.
    public static func discover(env: [String: String] = ProcessInfo.processInfo.environment,
                                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                projectDir: URL? = nil, includeSystemDirs: Bool = true,
                                probe: (URL) -> String? = { SkillsCLI.probeVersion($0) }) -> [SkillsLauncher] {
        let fm = FileManager.default
        func isExec(_ u: URL) -> Bool { fm.isExecutableFile(atPath: u.path) }
        var out: [SkillsLauncher] = []
        var seenReal = Set<String>()

        if let p = projectDir {
            // Binario de PROJETO e codigo de terceiros: NUNCA e executado na descoberta (nem `--version`). A versao vem de dado estatico
            // (`node_modules/skills/package.json`) e `choose` so o usa se o usuario CONFIAR naquele projeto explicitamente.
            let local = p.appendingPathComponent("node_modules/.bin/skills")
            if isExec(local), seenReal.insert(local.resolvingSymlinksInPath().path).inserted {
                out.append(SkillsLauncher(kind: .projectLocal, argv: [local.path], origin: "projeto", version: staticVersion(projectDir: p),
                                          note: "codigo do projeto: so com confianca explicita; versao lida do package.json, nao executada", trusted: false))
            }
        }
        let dirs = searchDirs(env: env, home: home, includeSystem: includeSystemDirs)
        for d in dirs {
            let bin = d.appendingPathComponent("skills")
            guard isExec(bin) else { continue }
            let real = bin.resolvingSymlinksInPath().path
            guard seenReal.insert(real).inserted else { continue }   // varios caminhos para o mesmo arquivo = um lancador
            let trusted = isTrusted(bin)
            // Binario nao confiavel (dono estranho / gravavel por outros) NAO e executado nem para `--version`.
            out.append(SkillsLauncher(kind: .installed, argv: [bin.path], origin: originOf(real), version: trusted ? probe(bin) : nil,
                                      note: trusted ? nil : "dono/permissoes inseguros (gravavel por outros): ignorado", trusted: trusted))
        }
        // Runners: a mesma salvaguarda que o shell do usuario aplica (`socket npx`, que filtra pacotes) vale aqui; sem `socket`,
        // o runner existe mas fica marcado como sem filtro.
        func find(_ n: String) -> URL? { dirs.map { $0.appendingPathComponent(n) }.first(where: { isExec($0) && isTrusted($0) }) }
        let socket = find("socket")
        if let npx = find("npx") {
            // CAMINHO ABSOLUTO do npx validado: `socket npx` por nome deixaria o PATH escolher outro npx (inclusive um recusado acima).
            let argv = (socket.map { [$0.path, npx.path] } ?? [npx.path]) + ["skills"]
            out.append(SkillsLauncher(kind: .runnerNpx, argv: argv, origin: "npx",
                                      note: socket == nil ? "baixa codigo de rede SEM filtro `socket`" : "via socket (filtro de pacotes); baixa na 1a execucao"))
        }
        if let bunx = find("bunx") { out.append(SkillsLauncher(kind: .runnerBunx, argv: [bunx.path, "skills"], origin: "bunx", note: "baixa codigo de rede; sem filtro `socket` aqui")) }
        if let pnpm = find("pnpm") { out.append(SkillsLauncher(kind: .runnerPnpm, argv: [pnpm.path, "dlx", "skills"], origin: "pnpm", note: "baixa codigo de rede; sem filtro `socket` aqui")) }
        return out
    }

    /// Escolhe o lancador: o primeiro BINARIO instalado, confiavel e validado (versao conhecida). Projeto local so com
    /// `trustProjectLocal`. Runner so se `allowDownloading` (confirmado pelo usuario). Nunca baixa codigo por conta propria.
    public static func choose(_ l: [SkillsLauncher], allowDownloading: Bool = false, trustProjectLocal: Bool = false) -> SkillsLauncher? {
        if let installed = l.first(where: { !$0.downloadsCode && $0.version != nil && ($0.trusted || ($0.kind == .projectLocal && trustProjectLocal)) }) { return installed }
        return allowDownloading ? l.first(where: { $0.downloadsCode && $0.trusted }) : nil
    }

    /// Versoes diferentes entre binarios instalados (ex.: brew 1.7.2 x bun 1.5.0): quem escreve o lock importa.
    public static func versionSkew(_ l: [SkillsLauncher]) -> [String: [String]] {
        var byVersion: [String: [String]] = [:]
        for x in l where !x.downloadsCode { if let v = x.version { byVersion[v, default: []].append(x.origin) } }
        return byVersion.count > 1 ? byVersion : [:]
    }

    /// Versao do `skills` de um projeto lida do JSON (sem executar nada).
    static func staticVersion(projectDir: URL) -> String? {
        let pkg = projectDir.appendingPathComponent("node_modules/skills/package.json")
        guard let d = try? Data(contentsOf: pkg), d.count < 1 << 20,
              let v = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["version"] as? String,
              v.range(of: #"^\d+\.\d+\.\d+[\w.+-]*$"#, options: .regularExpression) != nil else { return nil }
        return v
    }

    /// Ambiente do processo filho em ALLOWLIST: nada de `NODE_OPTIONS`, `NODE_PATH`, `DYLD_*`, `npm_config_*` herdados do app. O PATH e
    /// reconstruido com pastas absolutas conhecidas (um app GUI tem PATH minimo e `#!/usr/bin/env node` falharia sem ele).
    public enum ListUnavailable: Error, LocalizedError, Equatable {
        case needsConfirmation, failed(String)
        public var errorDescription: String? {
            switch self {
            case .needsConfirmation: "o lançador baixa código da rede e só roda com confirmação"
            case .failed(let why): "a listagem do repositório falhou (\(why))"
            }
        }
    }

    /// Nomes das skills de uma fonte, SEM instalar (`add --list`). Binario instalado e confiavel apenas: runner (npx...) baixa codigo e
    /// so roda com a confirmacao do plano, nao antes dela. Sem token do GitHub (so o plano, depois, pode repassa-lo).
    public static func listRepoSkills(source: String, launcher: SkillsLauncher, env: [String: String] = ProcessInfo.processInfo.environment,
                                      timeout: TimeInterval = 120) async throws -> (names: [String], complete: Bool) {
        guard !launcher.downloadsCode else { throw ListUnavailable.needsConfirmation }
        let cmd = try SkillsCommands.addList(source: source)
        let out = try await ProcessRunner.run(launcher.argv + cmd.argv, env: childEnvironment(from: env), cwd: FileManager.default.homeDirectoryForCurrentUser, timeout: timeout)
        guard out.succeeded else { throw ListUnavailable.failed(out.timedOut ? "tempo esgotado" : "saiu com \(out.exit)") }
        return SkillsCommands.listing(out.stdout)
    }

    /// `forwardTokens`: tokens do GitHub so vao para BINARIO instalado e confiavel; runners (que baixam e executam codigo de rede) nunca os recebem.
    /// O PATH so inclui pastas CONFIAVEIS (dono = usuario/root, sem escrita de grupo/outros).
    public static func childEnvironment(from env: [String: String], home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                        forwardTokens: Bool = false) -> [String: String] {
        var keep = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME",
                    "CODEX_HOME", "CLAUDE_CONFIG_DIR", "VIBE_HOME", "HERMES_HOME", "AUTOHAND_HOME", "GROK_HOME", "SARVAM_HOME"]
        // NUNCA repassar proxy (HTTPS_PROXY pode ter usuario:senha) nem SSH_AUTH_SOCK (acesso as chaves SSH) nem certificados:
        // decisao do usuario (15/10). Nao reintroduzir sem ele pedir explicitamente.
        if forwardTokens { keep += ["GITHUB_TOKEN", "GH_TOKEN"] }
        var out = env.filter { keep.contains($0.key) }
        out["PATH"] = (searchDirs(env: env, home: home).filter { isTrustedPath($0) }.map(\.path) + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        out["CI"] = "1"; out["NO_COLOR"] = "1"        // sem prompts/cores (o CLI trata CI como nao interativo)
        return out
    }

    /// `skills --version` (binario instalado e confiavel: nao baixa nada). nil se nao responde em `timeout` s (SIGKILL +3 s) ou nao imprime versao.
    /// Usa o `ProcessRunner` (o mesmo com timeout/limite de bytes): ele retoma pelo termino do FILHO, entao um processo neto que segura o
    /// pipe aberto nao trava mais a descoberta (o antigo `readDataToEndOfFile` esperava o EOF, que nunca chegava).
    /// Chamar fora da main thread. O semaforo e um teto duro extra: mesmo que o runner falhe, o chamador volta.
    public static func probeVersion(_ exe: URL, timeout: TimeInterval = 10) -> String? {
        let sem = DispatchSemaphore(value: 0)
        final class Slot: @unchecked Sendable { var out: ProcessOutput? }
        let slot = Slot(), env = childEnvironment(from: ProcessInfo.processInfo.environment)
        Task.detached {
            slot.out = try? await ProcessRunner.run([exe.path, "--version"], env: env, timeout: timeout, killGrace: 3, maxBytes: 4096)
            sem.signal()
        }
        guard sem.wait(timeout: .now() + timeout + 8) == .success, let o = slot.out, o.exit == 0, !o.timedOut else { return nil }
        // Aceita "1.7.2" e "skills 1.7.2": pega o primeiro token com cara de versao.
        return o.stdout.range(of: #"\d+\.\d+\.\d+[\w.+-]*"#, options: .regularExpression).map { String(o.stdout[$0]) }
    }
}

/// Comandos do `skills` que o app sabe montar. Argumentos de usuario sao VALIDADOS (nada que comece com `-`, nem `..`, nem espaco):
/// um nome de skill ou fonte nunca vira opcao do CLI nem sai da pasta esperada.
public enum SkillsCommands {
    public enum Invalid: Error, Equatable { case argument(String) }

    /// `allowLeadingDot`: so para NOME de skill (`.clawness`). Fonte de instalacao nunca comeca com ponto (`./x` seria caminho relativo ao cwd).
    static func safe(_ s: String, allowLeadingDot: Bool = false) throws -> String {
        let first = allowLeadingDot ? "A-Za-z0-9." : "A-Za-z0-9"
        guard s.range(of: "^[\(first)][A-Za-z0-9._/@:~+-]{0,255}$", options: .regularExpression) != nil, s != ".",
              !s.contains(".."), !s.contains("//"), !s.hasSuffix("/") else { throw Invalid.argument(s) }
        return s
    }
    /// Comando JA VALIDADO: so estas funcoes constroem um `Command`, e o `GuardedRun` so aceita ele (nunca argv cru).
    /// `expectedRemovals`: quantas skills este comando deve tirar do lock (0 = nenhuma): o pos-check usa isso.
    /// `targets`: nomes que o comando atinge (vazio no `update` = todas do lock): o `GuardedRun` arquiva antes e confere depois.
    public struct Command: Sendable, Equatable {
        public let argv: [String]
        public let expectedRemovals: Int
        public let targets: [String]
        fileprivate init(_ argv: [String], removals: Int = 0, targets: [String] = []) { self.argv = argv; self.expectedRemovals = removals; self.targets = targets }
    }

    public static func update(names: [String] = []) throws -> Command {
        let n = try names.map { try safe($0, allowLeadingDot: true) }
        return Command(["update", "-g", "-y"] + n, targets: n)
    }
    /// `skills add <fonte> --list`: lista as skills do repositorio SEM instalar (cli.mjs 1.7.2). Nao toca no lock nem na pasta global.
    public static func addList(source: String) throws -> Command { Command(["add", try safe(source), "--list"]) }

    /// Nomes na saida de `--list`. A saida e texto para humanos (cores, barra do clack, grupos): le o MENOR recuo positivo depois de
    /// "Available Skills" e fica com as linhas de uma palavra so nesse recuo (a descricao vem mais recuada). Falha segura: o que
    /// nao reconhecer nao entra, e o chamador diz que a lista pode estar incompleta.
    public static func listedNames(_ stdout: String) -> [String] { listing(stdout).names }

    /// `complete` = TODA linha no recuo dos nomes foi reconhecida como nome. Uma linha estranha (nome com espaco, formato novo) torna a
    /// lista nao verificada: quem usa nao pode tratar "nao apareceu" como "nao existe".
    public static func listing(_ stdout: String) -> (names: [String], complete: Bool) {
        let plain = stdout.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        var rows: [(indent: Int, text: String)] = []
        var seen = false
        for raw in plain.split(separator: "\n", omittingEmptySubsequences: false) {
            if !seen { seen = raw.contains("Available Skills"); continue }
            if raw.contains("Use --skill") { break }
            let line = raw.drop { "│┃|".contains($0) }
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            rows.append((line.prefix { $0 == " " }.count, text))
        }
        guard let base = rows.map(\.indent).filter({ $0 > 0 }).min() else { return ([], false) }
        var out: [String] = [], complete = true
        for r in rows where r.indent == base {
            if r.text.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$", options: .regularExpression) != nil { if !out.contains(r.text) { out.append(r.text) } }
            else { complete = false }
        }
        return (out, complete && !out.isEmpty)
    }

    /// `only` (nomes ja listados e conferidos): instala SO esses (`--skill`). O repositorio pode mudar entre a listagem e o comando;
    /// sem isto o `add` instalaria o que aparecer, inclusive nomes que ninguem conferiu.
    public static func add(source: String, only: [String] = []) throws -> Command {
        let names = try only.map { try safe($0) }
        let pick = names.isEmpty ? [] : ["--skill"] + names
        return Command(["add", try safe(source)] + pick + ["-g", "-y", "--json"])
    }
    public static func remove(names: [String]) throws -> Command {
        guard !names.isEmpty else { throw Invalid.argument("(vazio)") }   // erro tipado, nunca crash do app
        let n = try names.map { try safe($0, allowLeadingDot: true) }
        return Command(["remove", "-g", "-y"] + n, removals: Set(names).count, targets: n)
    }
    public static let list = Command(["ls", "-g", "--json"])
}

public struct ProcessOutput: Sendable, Equatable { public let exit: Int32; public let stdout: String; public let stderr: String; public let timedOut: Bool; public var truncated = false
    /// Sucesso = saiu com 0 E nao foi morto por tempo (node pode tratar o SIGTERM e sair com 0: o comando nao terminou -- revisao 11).
    public var succeeded: Bool { exit == 0 && !timedOut }
}

enum ProcessRunner {
    private final class Box: @unchecked Sendable { let lock = NSLock(); var out = Data(), err = Data(), timedOut = false, resumed = false, truncated = false }

    /// Executa `argv` (argv[0] absoluto) lendo stdout/stderr em paralelo (sem deadlock), com limite de bytes e de tempo. No estouro do
    /// tempo: SIGTERM e, 5 s depois, SIGKILL; a continuation e retomada pelo `terminationHandler` (nunca pendura esperando o filho).
    static func run(_ argv: [String], env: [String: String], cwd: URL? = nil, timeout: TimeInterval, killGrace: TimeInterval = 5, maxBytes: Int = 1 << 20) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { cont in
            let p = Process(), o = Pipe(), e = Pipe(), box = Box()
            p.executableURL = URL(fileURLWithPath: argv[0]); p.arguments = Array(argv.dropFirst())
            p.environment = env; p.currentDirectoryURL = cwd; p.standardOutput = o; p.standardError = e
            func pump(_ pipe: Pipe, out: Bool) {
                pipe.fileHandleForReading.readabilityHandler = { [box] h in
                    let d = h.availableData
                    if d.isEmpty { h.readabilityHandler = nil; return }
                    box.lock.lock(); defer { box.lock.unlock() }
                    if out { let room = maxBytes - box.out.count; if room > 0 { box.out.append(d.prefix(room)) }; if d.count > max(room, 0) { box.truncated = true } }
                    else { let room = maxBytes - box.err.count; if room > 0 { box.err.append(d.prefix(room)) }; if d.count > max(room, 0) { box.truncated = true } }
                }
            }
            pump(o, out: true); pump(e, out: false)
            p.terminationHandler = { [box] proc in
                // pequena folga para os handlers drenarem o fim da saida; depois resume UMA vez. No tempo esgotado, so DEPOIS do
                // SIGKILL ao grupo: quem confere o lock em seguida nao pode correr com um filho ainda gravando.
                box.lock.lock(); let wait = box.timedOut ? killGrace + 0.1 : 0.1; box.lock.unlock()
                DispatchQueue.global().asyncAfter(deadline: .now() + wait) {
                    o.fileHandleForReading.readabilityHandler = nil; e.fileHandleForReading.readabilityHandler = nil
                    box.lock.lock()
                    guard !box.resumed else { box.lock.unlock(); return }
                    box.resumed = true
                    let result = ProcessOutput(exit: proc.terminationStatus, stdout: String(decoding: box.out, as: UTF8.self),
                                               stderr: String(decoding: box.err, as: UTF8.self), timedOut: box.timedOut, truncated: box.truncated)
                    box.lock.unlock()
                    cont.resume(returning: result)
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error); return }
            let pid = p.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [box] in
                guard p.isRunning else { return }
                box.lock.lock(); box.timedOut = true; box.lock.unlock()
                p.terminate()   // no macOS o Foundation poe o filho em grupo proprio (pgid == pid) e o SIGTERM ja vai ao grupo
                // SIGKILL ao GRUPO, mesmo com o lancador ja morto: filho que trata TERM (npm) seguiria gravando o lock (P-17).
                // Grupo vazio = ESRCH, inofensivo.
                DispatchQueue.global().asyncAfter(deadline: .now() + killGrace) { kill(-pid, SIGKILL) }
            }
        }
    }
}

/// Execucao protegida de qualquer comando que possa ESCREVER o lock: valida antes, faz backup validado, roda, valida depois.
/// O app nunca escreve o lock por conta propria aqui: quem escreve e o `skills`; o app so garante que da para voltar
/// (`LockFile.restore(from:)`).
public enum GuardedRun {
    public enum Refused: Error, Equatable {
        case lockNotOk(LockFile.Integrity), launcherNeedsConfirmation(String), launcherNotTrusted(String), lockChangedDuringPrecheck
    }

    public struct Report: Sendable {
        public let launcher: SkillsLauncher
        public let output: ProcessOutput
        public let before: Int
        public let after: LockFile.Inspection   // estado do lock DEPOIS (e depois da restauracao automatica, se houve)
        public let backup: URL?                 // lock de ANTES (validado)
        public let suspect: Bool                // algo fora do esperado aconteceu com o lock
        public let restored: Bool               // assinatura de destruicao (invalido/ausente/zerado): o app JA devolveu o backup
        public var restoreError: String? = nil  // destruido e a devolucao do backup FALHOU: dizer com o caminho do backup
        public var historyError: String? = nil  // o comando rodou, mas o historico duravel nao foi gravado (dizer, nunca virar "falhou")
        public var archived: [URL] = []         // registros do `SkillArchive` gravados ANTES de update/remove
        public var missingAfter: [SkillArchive.Missing] = []   // alvos de update/add que sumiram ou quebraram depois do comando
    }

    /// Todo executavel absoluto do prefixo do lancador (`skills`, ou `socket` + `npx`) precisa existir e ser confiavel NA HORA de
    /// executar; o argv passa a usar o caminho RESOLVIDO (uma troca de symlink depois da checagem nao redireciona a execucao).
    /// Projeto local so com confianca explicita. Janela residual: quem consegue trocar o arquivo ja escreve na pasta do usuario.
    static func validatedArgv(_ l: SkillsLauncher, trustProjectLocal: Bool) throws -> [String] {
        if l.kind == .projectLocal, !trustProjectLocal { throw Refused.launcherNeedsConfirmation(l.argv.joined(separator: " ")) }
        guard l.trusted || (l.kind == .projectLocal && trustProjectLocal) else { throw Refused.launcherNotTrusted(l.argv[0]) }
        var argv = l.argv
        for i in argv.indices.prefix(2) where argv[i].hasPrefix("/") {          // argv[0] e, no `socket <npx>`, argv[1]
            let u = URL(fileURLWithPath: argv[i])
            guard FileManager.default.isExecutableFile(atPath: u.path), (l.kind == .projectLocal && trustProjectLocal) || SkillsCLI.isTrusted(u)
            else { throw Refused.launcherNotTrusted(argv[i]) }
            argv[i] = u.resolvingSymlinksInPath().path
        }
        return argv
    }

    /// `baseline`: contagem normal do app (guard "shrunk" tambem ANTES de rodar). Depois de rodar: comando comum suspeita de queda >50% ou
    /// lock zerado; `remove` de N nomes aceita perder ate N entradas (perder MAIS que isso e suspeito). Se o lock saiu destruido
    /// (invalido, ausente ou zerado sem ser o pedido), com `autoRestore` o backup validado de ANTES volta na hora (e fica registrado).
    public static func run(_ command: SkillsCommands.Command, launcher: SkillsLauncher, allowDownloading: Bool = false, trustProjectLocal: Bool = false,
                           lock: LockFile, backup: Backup, baseline: Int? = nil, autoRestore: Bool = true, archive: URL? = nil, forwardGitHubToken: Bool = false,
                           env: [String: String] = ProcessInfo.processInfo.environment, cwd: URL? = nil, timeout: TimeInterval = 600) async throws -> Report {
        if launcher.downloadsCode, !allowDownloading { throw Refused.launcherNeedsConfirmation(launcher.argv.joined(separator: " ")) }
        let argv = try validatedArgv(launcher, trustProjectLocal: trustProjectLocal)
        let pre = lock.inspect(previousCount: baseline)
        let op = command.argv.first ?? ""
        // Maquina nova: sem lock E sem pasta global com conteudo, o primeiro `add` e o que cria o lock. Lock ausente com skills na pasta
        // (o incidente de 12/10) continua recusado: ali rodar o CLI pode piorar. Pasta ilegivel -> nil -> existe -> NAO e nova (falha fechada).
        // Tambem: o app NUNCA viu um lock (`baseline` nil) -- skills postas a mao na pasta, sem nunca ter rodado o CLI: nao ha lock
        // para restaurar e o `add` nao apaga as outras pastas (antes: "restaure o lock" sem lock nenhum, caca de 15/10).
        let emptyDepot = (try? FileManager.default.contentsOfDirectory(atPath: lock.skillsDir.path))
            .map { $0.allSatisfy { $0 == ".DS_Store" } } ?? !FileManager.default.fileExists(atPath: lock.skillsDir.path)
        let fresh = op == "add" && pre.integrity == .missing && (emptyDepot || baseline == nil)
        let n: Int
        if case .ok(let c) = pre.integrity { n = c } else if fresh { n = 0 } else { throw Refused.lockNotOk(pre.integrity) }   // lock ruim: nao piorar
        let saved = fresh ? nil : try backup.snapshot([lock.url], reason: "pre-skills-cli", validate: LockFile.isValidLock)
        // O lock pode ter mudado entre a checagem e o backup (escrita nao atomica de outro processo): o backup so vale se ainda for o mesmo.
        guard lock.inspect(previousCount: baseline).integrity == pre.integrity else { throw Refused.lockChangedDuringPrecheck }
        // Arquivo da skill (texto do SKILL.md + entrada do lock) ANTES de update/remove; falha ao gravar = o comando nao roda.
        let lockNames = (pre.snapshot?.entries.keys).map { Array($0).sorted() } ?? []
        let targets = command.targets.isEmpty ? lockNames : command.targets
        var archived: [URL] = []
        if let archive, op == "update" || op == "remove" { archived = try SkillArchive.save(targets, op: op, lock: lock, root: archive) }
        let okBefore = op == "update" ? Set(targets).subtracting(SkillArchive.verify(targets, lock: lock).map(\.name)) : []
        // token do GitHub: so com a opcao LIGADA pelo usuario (padrao desligado, 15/10) e so para binario instalado e confiavel
        let forwardTokens = forwardGitHubToken && !launcher.downloadsCode && launcher.kind != .projectLocal
        let out = try await ProcessRunner.run(argv + command.argv, env: SkillsCLI.childEnvironment(from: env, forwardTokens: forwardTokens), cwd: cwd, timeout: timeout)
        var post = lock.inspect()
        var suspect = false, destroyed = false
        switch post.integrity {
        case .ok(let count):
            let allowedMin = max(0, n - command.expectedRemovals)
            if command.expectedRemovals > 0 { suspect = count < allowedMin }
            else { suspect = (n >= 4 && count * 2 < n) || (n > 0 && count == 0) }
            destroyed = suspect && count == 0 && n > 0
        case .invalid, .missing: suspect = true; destroyed = !fresh   // maquina nova: nao havia lock para restaurar
        case .unreadable, .oldVersion, .newerVersion, .shrunk: suspect = true   // nao e a assinatura de destruicao: decisao do usuario
        }
        var restored = false, restoreError: String?
        if destroyed, autoRestore, let saved {
            // O comando JA rodou: falha ao restaurar vira parte do relatorio, nunca "comando recusado" (antes o erro saia daqui e a
            // saida do CLI e o estado do lock se perdiam -- caca de 15/10)
            do { try lock.restore(from: saved, backup: backup); restored = true } catch { restoreError = "\(error)" }
            post = lock.inspect()
        }
        // update: os alvos continuam no lock e na pasta global? add: as entradas NOVAS do lock tem SKILL.md valido?
        // So o que estava BOM antes conta (entrada orfa de antes nao "sumiu depois do update").
        let after = Set(post.snapshot.map { Array($0.entries.keys) } ?? [])
        let check = op == "update" ? targets.filter(okBefore.contains) : op == "add" ? after.subtracting(lockNames).sorted() : []
        return Report(launcher: launcher, output: out, before: n, after: post, backup: saved, suspect: suspect, restored: restored,
                      restoreError: restoreError, archived: archived, missingAfter: SkillArchive.verify(check, lock: lock))
    }
}

public extension Database {
    /// Executa e registra no historico duravel (sucesso, suspeita ou restauracao automatica): a rastreabilidade nao depende do chamador lembrar.
    func runSkills(_ command: SkillsCommands.Command, launcher: SkillsLauncher, allowDownloading: Bool = false, trustProjectLocal: Bool = false,
                   lock: LockFile, backup: Backup, autoRestore: Bool = true, archive: URL? = nil, forwardGitHubToken: Bool = false, timeout: TimeInterval = 600) async throws -> GuardedRun.Report {
        let baseline = try lastKnownLockCount()
        var r: GuardedRun.Report
        do {
            r = try await GuardedRun.run(command, launcher: launcher, allowDownloading: allowDownloading, trustProjectLocal: trustProjectLocal,
                                         lock: lock, backup: backup, baseline: baseline, autoRestore: autoRestore, archive: archive, forwardGitHubToken: forwardGitHubToken, timeout: timeout)
        } catch {
            do { try recordRecovery(kind: "skills-cli", skill: command.argv.first ?? "?", source: launcher.argv.joined(separator: " "), result: "refused", error: "\(error)") }
            catch let h { throw HistoryNotRecorded(done: "comando recusado (\(error))", underlying: h) }
            throw error
        }
        // O comando JA rodou (o lock pode ter mudado ou sido restaurado): falha ao registrar nao pode apagar o relatorio.
        do {
            try recordRecovery(kind: "skills-cli", skill: command.argv.first ?? "?", source: launcher.argv.joined(separator: " "),
                               evidence: launcher.version, backup: r.backup?.path, before: "\(r.before)", after: "\(r.after.integrity)",
                               result: r.restoreError != nil ? "restore-failed" : r.restored ? "restored" : (r.suspect ? "suspect" : "ok"),
                               error: r.restoreError ?? (r.output.succeeded ? nil : r.output.timedOut ? "tempo esgotado (exit \(r.output.exit))" : "exit \(r.output.exit)"))
        } catch { r.historyError = "\(error)" }
        return r
    }
}
