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
        let fromPath = (env["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: String($0)) }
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
        let fm = FileManager.default
        func ok(_ u: URL) -> Bool {
            guard let a = try? fm.attributesOfItem(atPath: u.path),
                  let owner = (a[.ownerAccountID] as? NSNumber)?.uint32Value, let perm = (a[.posixPermissions] as? NSNumber)?.intValue else { return false }
            return (owner == getuid() || owner == 0) && perm & 0o022 == 0
        }
        let real = exe.resolvingSymlinksInPath()
        return ok(real) && ok(real.deletingLastPathComponent())
    }

    /// Descobre TODOS os lancadores (nao so o primeiro). `probe` devolve a versao de um binario instalado (injetavel em teste).
    /// Ordem de preferencia no retorno: projeto local > binarios instalados > runners.
    public static func discover(env: [String: String] = ProcessInfo.processInfo.environment,
                                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                projectDir: URL? = nil, includeSystemDirs: Bool = true,
                                probe: (URL) -> String? = SkillsCLI.probeVersion) -> [SkillsLauncher] {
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
            let argv = (socket.map { [$0.path, "npx"] } ?? [npx.path]) + ["skills"]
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
    public static func childEnvironment(from env: [String: String], home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String: String] {
        let keep = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME",
                    "CODEX_HOME", "CLAUDE_CONFIG_DIR", "VIBE_HOME", "HERMES_HOME", "AUTOHAND_HOME", "GROK_HOME", "SARVAM_HOME", "GITHUB_TOKEN", "GH_TOKEN"]
        var out = env.filter { keep.contains($0.key) }
        out["PATH"] = (searchDirs(env: env, home: home).map(\.path) + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        out["CI"] = "1"; out["NO_COLOR"] = "1"        // sem prompts/cores (o CLI trata CI como nao interativo)
        return out
    }

    /// `skills --version` (binario instalado e confiavel: nao baixa nada). nil se nao responde em 15 s (SIGKILL em 18 s) ou nao imprime versao.
    public static func probeVersion(_ exe: URL) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = exe; p.arguments = ["--version"]; p.standardOutput = out; p.standardError = Pipe(); p.environment = childEnvironment(from: ProcessInfo.processInfo.environment)
        guard (try? p.run()) != nil else { return nil }
        let pid = p.processIdentifier
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        let hard = DispatchWorkItem { if p.isRunning { kill(pid, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: killer)
        DispatchQueue.global().asyncAfter(deadline: .now() + 18, execute: hard)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel(); hard.cancel()
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.range(of: #"^\d+\.\d+\.\d+[\w.+-]*$"#, options: .regularExpression) != nil ? s : nil
    }
}

/// Comandos do `skills` que o app sabe montar. Argumentos de usuario sao VALIDADOS (nada que comece com `-`, nem `..`, nem espaco):
/// um nome de skill ou fonte nunca vira opcao do CLI nem sai da pasta esperada.
public enum SkillsCommands {
    public enum Invalid: Error, Equatable { case argument(String) }

    static func safe(_ s: String) throws -> String {
        guard s.range(of: #"^[A-Za-z0-9][A-Za-z0-9._/@:~+-]{0,255}$"#, options: .regularExpression) != nil,
              !s.contains(".."), !s.contains("//"), !s.hasSuffix("/") else { throw Invalid.argument(s) }
        return s
    }
    public static func update(names: [String] = []) throws -> [String] { ["update", "-g", "-y"] + (try names.map(safe)) }
    public static func add(source: String) throws -> [String] { ["add", try safe(source), "-g", "-y", "--json"] }
    public static func remove(names: [String]) throws -> [String] {
        guard !names.isEmpty else { throw Invalid.argument("(vazio)") }   // erro tipado, nunca crash do app
        return ["remove", "-g", "-y"] + (try names.map(safe))
    }
    public static let list = ["ls", "-g", "--json"]
}

public struct ProcessOutput: Sendable, Equatable { public let exit: Int32; public let stdout: String; public let stderr: String; public let timedOut: Bool }

enum ProcessRunner {
    private final class Box: @unchecked Sendable { let lock = NSLock(); var out = Data(), err = Data(), timedOut = false, resumed = false }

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
                    if out { let room = maxBytes - box.out.count; if room > 0 { box.out.append(d.prefix(room)) } }
                    else { let room = maxBytes - box.err.count; if room > 0 { box.err.append(d.prefix(room)) } }
                }
            }
            pump(o, out: true); pump(e, out: false)
            p.terminationHandler = { [box] proc in
                // pequena folga para os handlers drenarem o fim da saida; depois resume UMA vez
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
                    o.fileHandleForReading.readabilityHandler = nil; e.fileHandleForReading.readabilityHandler = nil
                    box.lock.lock()
                    guard !box.resumed else { box.lock.unlock(); return }
                    box.resumed = true
                    let result = ProcessOutput(exit: proc.terminationStatus, stdout: String(decoding: box.out, as: UTF8.self),
                                               stderr: String(decoding: box.err, as: UTF8.self), timedOut: box.timedOut)
                    box.lock.unlock()
                    cont.resume(returning: result)
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error); return }
            let pid = p.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [box] in
                guard p.isRunning else { return }
                box.lock.lock(); box.timedOut = true; box.lock.unlock()
                p.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + killGrace) { if p.isRunning { kill(pid, SIGKILL) } }
            }
        }
    }
}

/// Execucao protegida de qualquer comando que possa ESCREVER o lock: valida antes, faz backup validado, roda, valida depois.
/// O app nunca escreve o lock por conta propria aqui: quem escreve e o `skills`; o app so garante que da para voltar
/// (`LockFile.restore(from:)`).
public enum GuardedRun {
    public enum Refused: Error, Equatable { case lockNotOk(LockFile.Integrity), launcherNeedsConfirmation(String), launcherNotTrusted(String) }

    public struct Report: Sendable {
        public let launcher: SkillsLauncher
        public let output: ProcessOutput
        public let before: Int
        public let after: LockFile.Inspection
        public let backup: URL?          // lock de ANTES: e o que se restaura se `suspect`
        public let suspect: Bool         // o lock depois da execucao nao esta .ok (corrompido/invalido/versao nova/encolheu sem ser esperado)
    }

    /// `baseline`: contagem normal do app (guard "shrunk" tambem ANTES de rodar). `expectsShrink`: o comando e uma remocao pedida pelo
    /// usuario (ex.: `remove` de varias skills): encolher e esperado e nao e "suspeito" (continua exigindo lock valido).
    public static func run(_ args: [String], launcher: SkillsLauncher, allowDownloading: Bool = false, lock: LockFile, backup: Backup, baseline: Int? = nil,
                           expectsShrink: Bool = false, env: [String: String] = ProcessInfo.processInfo.environment, cwd: URL? = nil, timeout: TimeInterval = 600) async throws -> Report {
        if launcher.downloadsCode, !allowDownloading { throw Refused.launcherNeedsConfirmation(launcher.argv.joined(separator: " ")) }
        // Revalida NA HORA de executar (o binario pode ter sido trocado depois da descoberta).
        let exe = URL(fileURLWithPath: launcher.argv[0])
        guard FileManager.default.isExecutableFile(atPath: exe.path), SkillsCLI.isTrusted(exe) else { throw Refused.launcherNotTrusted(exe.path) }
        let pre = lock.inspect(previousCount: baseline)
        guard case .ok(let n) = pre.integrity else { throw Refused.lockNotOk(pre.integrity) }   // lock ruim: nao piorar
        let saved = try backup.snapshot([lock.url], reason: "pre-skills-cli", validate: LockFile.isValidLock)
        let out = try await ProcessRunner.run(launcher.argv + args, env: SkillsCLI.childEnvironment(from: env), cwd: cwd, timeout: timeout)
        let post = lock.inspect(previousCount: expectsShrink ? nil : n)
        let suspect: Bool
        if case .ok = post.integrity { suspect = false } else { suspect = true }
        return Report(launcher: launcher, output: out, before: n, after: post, backup: saved, suspect: suspect)
    }
}
