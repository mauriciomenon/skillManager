import Foundation

/// Uma forma de executar o CLI `skills` (vercel-labs/skills). O app NAO reimplementa instalar/atualizar/remover: delega a ele.
/// Pode haver varias formas na mesma maquina (binario do Homebrew, npm/bun/pnpm global, node_modules do projeto, npx/bunx/pnpm dlx)
/// e VERSOES DIFERENTES entre elas: um CLI antigo pode zerar um lock mais novo. Por isso toda execucao descobre e valida antes.
public struct SkillsLauncher: Sendable, Equatable {
    public enum Kind: String, Sendable { case projectLocal, installed, runnerNpx, runnerBunx, runnerPnpm }
    public let kind: Kind
    public let argv: [String]       // prefixo do comando; argumentos do `skills` vao depois. argv[0] e caminho absoluto.
    public let origin: String       // brew | bun | pnpm | npm | projeto | path | npx | bunx | pnpm
    public var version: String?     // so para binarios instalados (rodar --version nao baixa nada)
    public var note: String?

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
                                          note: "codigo do projeto: so com confianca explicita; versao lida do package.json, nao executada"))
            }
        }
        for d in searchDirs(env: env, home: home, includeSystem: includeSystemDirs) {
            let bin = d.appendingPathComponent("skills")
            guard isExec(bin) else { continue }
            let real = bin.resolvingSymlinksInPath().path
            guard seenReal.insert(real).inserted else { continue }   // varios caminhos para o mesmo arquivo = um lancador
            out.append(SkillsLauncher(kind: .installed, argv: [bin.path], origin: originOf(real), version: probe(bin), note: nil))
        }
        // Runners: a mesma salvaguarda que o shell do usuario aplica (`socket npx`, que filtra pacotes) vale aqui; sem `socket`,
        // o runner existe mas fica marcado como sem filtro.
        let dirs = searchDirs(env: env, home: home, includeSystem: includeSystemDirs)
        func find(_ n: String) -> URL? { dirs.map { $0.appendingPathComponent(n) }.first(where: isExec) }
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

    /// Escolhe o lancador: o primeiro BINARIO instalado e validado (versao conhecida). Runner so se `allowDownloading` (confirmado pelo
    /// usuario). Nunca baixa codigo por conta propria.
    public static func choose(_ l: [SkillsLauncher], allowDownloading: Bool = false, trustProjectLocal: Bool = false) -> SkillsLauncher? {
        if let installed = l.first(where: { !$0.downloadsCode && $0.version != nil && ($0.kind != .projectLocal || trustProjectLocal) }) { return installed }
        return allowDownloading ? l.first(where: \.downloadsCode) : nil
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

    /// `skills --version` (binario instalado: nao baixa nada). nil se nao responde em 15 s ou nao imprime algo parecido com versao.
    public static func probeVersion(_ exe: URL) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = exe; p.arguments = ["--version"]; p.standardOutput = out; p.standardError = Pipe()
        var env = ProcessInfo.processInfo.environment; env["CI"] = "1"; env["NO_COLOR"] = "1"; p.environment = env
        guard (try? p.run()) != nil else { return nil }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.range(of: #"^\d+\.\d+\.\d+[\w.+-]*$"#, options: .regularExpression) != nil ? s : nil
    }
}

/// Comandos do `skills` que o app sabe montar. Argumentos de usuario sao VALIDADOS (nada que comece com `-` nem com espaco):
/// um nome de skill ou fonte nunca vira opcao do CLI.
public enum SkillsCommands {
    public enum Invalid: Error, Equatable { case argument(String) }

    static func safe(_ s: String) throws -> String {
        guard s.range(of: #"^[A-Za-z0-9][A-Za-z0-9._/@:~+-]{0,255}$"#, options: .regularExpression) != nil else { throw Invalid.argument(s) }
        return s
    }
    public static func update(names: [String] = []) throws -> [String] { ["update", "-g", "-y"] + (try names.map(safe)) }
    public static func add(source: String) throws -> [String] { ["add", try safe(source), "-g", "-y", "--json"] }
    public static func remove(names: [String]) throws -> [String] { precondition(!names.isEmpty); return ["remove", "-g", "-y"] + (try names.map(safe)) }
    public static let list = ["ls", "-g", "--json"]
}

public struct ProcessOutput: Sendable, Equatable { public let exit: Int32; public let stdout: String; public let stderr: String; public let timedOut: Bool }

enum ProcessRunner {
    private final class Box: @unchecked Sendable { let lock = NSLock(); var out = Data(), err = Data(), timedOut = false }

    /// Executa `argv` (argv[0] absoluto) lendo stdout/stderr em paralelo (sem deadlock), com limite de bytes e de tempo.
    static func run(_ argv: [String], env: [String: String], cwd: URL? = nil, timeout: TimeInterval, maxBytes: Int = 1 << 20) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process(), o = Pipe(), e = Pipe(), box = Box()
                p.executableURL = URL(fileURLWithPath: argv[0]); p.arguments = Array(argv.dropFirst())
                p.environment = env; p.currentDirectoryURL = cwd; p.standardOutput = o; p.standardError = e
                func pump(_ pipe: Pipe, _ write: @escaping @Sendable (Data) -> Void) {
                    pipe.fileHandleForReading.readabilityHandler = { h in
                        let d = h.availableData
                        if d.isEmpty { h.readabilityHandler = nil } else { box.lock.lock(); write(d); box.lock.unlock() }
                    }
                }
                pump(o) { [box] d in if box.out.count < maxBytes { box.out.append(d) } }
                pump(e) { [box] d in if box.err.count < maxBytes { box.err.append(d) } }
                do { try p.run() } catch { cont.resume(throwing: error); return }
                                let killer = DispatchWorkItem { [box] in if p.isRunning { box.lock.lock(); box.timedOut = true; box.lock.unlock(); p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                p.waitUntilExit(); killer.cancel()
                Thread.sleep(forTimeInterval: 0.05)   // deixa os handlers drenarem o fim da saida
                o.fileHandleForReading.readabilityHandler = nil; e.fileHandleForReading.readabilityHandler = nil
                box.lock.lock(); let (so, se) = (box.out, box.err); box.lock.unlock()
                cont.resume(returning: ProcessOutput(exit: p.terminationStatus, stdout: String(decoding: so, as: UTF8.self),
                                                     stderr: String(decoding: se, as: UTF8.self), timedOut: box.timedOut))
            }
        }
    }
}

/// Execucao protegida de qualquer comando que possa ESCREVER o lock: valida antes, faz backup validado, roda, valida depois.
/// O app nunca escreve o lock por conta propria aqui: quem escreve e o `skills`; o app so garante que da para voltar.
public enum GuardedRun {
    public enum Refused: Error, Equatable { case lockNotOk(LockFile.Integrity), launcherNeedsConfirmation(String) }

    public struct Report: Sendable {
        public let launcher: SkillsLauncher
        public let output: ProcessOutput
        public let before: Int
        public let after: LockFile.Inspection
        public let backup: URL?          // lock de ANTES: e o que se restaura se `suspect`
        public let suspect: Bool         // o lock depois da execucao nao esta .ok (ou encolheu): NAO rodar mais nada, restaurar o backup
    }

    public static func run(_ args: [String], launcher: SkillsLauncher, allowDownloading: Bool = false, lock: LockFile, backup: Backup, baseline: Int? = nil,
                           env: [String: String] = ProcessInfo.processInfo.environment, cwd: URL? = nil, timeout: TimeInterval = 600) async throws -> Report {
        if launcher.downloadsCode, !allowDownloading { throw Refused.launcherNeedsConfirmation(launcher.argv.joined(separator: " ")) }
        let pre = lock.inspect(previousCount: baseline)   // baseline do app: um lock ja esvaziado nao conta como .ok
        guard case .ok(let n) = pre.integrity else { throw Refused.lockNotOk(pre.integrity) }   // lock ruim: nao piorar
        let saved = try backup.snapshot([lock.url], reason: "pre-skills-cli", validate: LockFile.isValidLock)
        var childEnv = env
        childEnv["CI"] = "1"; childEnv["NO_COLOR"] = "1"        // sem prompts/cores (e o CLI trata CI como nao interativo)
        let out = try await ProcessRunner.run(launcher.argv + args, env: childEnv, cwd: cwd, timeout: timeout)
        let post = lock.inspect(previousCount: n)
        let suspect: Bool
        if case .ok = post.integrity { suspect = false } else { suspect = true }
        return Report(launcher: launcher, output: out, before: n, after: post, backup: saved, suspect: suspect)
    }
}
