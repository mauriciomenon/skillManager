import Foundation

/// Pasta que o app PROPOE (candidata fora do catalogo) ou que o usuario JA aprovou (candidata/projeto). Nada e escaneado sem aprovacao.
public struct RootProposal: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case candidate, project }
    public var id: String { path }
    public let path: String
    public let kind: Kind
    public let tool: String          // palpite pelo nome da pasta (`~/.fx/skills` -> fx); o usuario ve e decide
    public let skillCount: Int       // subpastas com SKILL.md (so lista nomes; nao le conteudo)
    public let approved: Bool
}

public enum RootApproval: Error, Equatable {
    case notACandidate(String)       // so se aprova o que o app propos: caminho arbitrario vindo da UI nao entra
    case badProject(String)          // relativo, inexistente, o proprio HOME, a raiz do disco ou dentro do deposito
}

public extension Database {
    /// Nome da ferramenta pelo primeiro componente depois do HOME (`.pi/agent/skills` -> pi), nao pelo pai imediato ("agent").
    static func toolGuess(for path: String, home: URL) -> String {
        let h = home.path
        let rel = path.hasPrefix(h + "/") ? String(path.dropFirst(h.count + 1)) : path
        var parts = rel.split(separator: "/").map(String.init)
        if parts.first == ".config", parts.count > 1 { parts.removeFirst() }
        return (parts.first ?? "?").trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    static func countSkills(in dir: URL) -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return 0 }
        return names.filter { fm.fileExists(atPath: dir.appendingPathComponent($0).appendingPathComponent("SKILL.md").path) }.count
    }

    /// (propostas ainda nao aprovadas, ja aprovadas). Somente leitura.
    func rootProposals(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser,
                       env: [String: String] = ProcessInfo.processInfo.environment) throws -> (proposed: [RootProposal], approved: [RootProposal]) {
        let approved = try approvedRoots()
        let known = StandardRoots.all(home: home, lock: lock, env: env, approved: approved)
        let proposed = Harnesses.candidates(home: home, known: known, env: env).map {
            RootProposal(path: $0.path, kind: .candidate, tool: Self.toolGuess(for: $0.path, home: home), skillCount: Self.countSkills(in: $0), approved: false)
        }
        let done = approved.candidates.map {
            RootProposal(path: $0.path, kind: .candidate, tool: $0.tool, skillCount: Self.countSkills(in: URL(fileURLWithPath: $0.path)), approved: true)
        } + approved.projects.map {
            RootProposal(path: $0, kind: .project, tool: URL(fileURLWithPath: $0).lastPathComponent, skillCount: 0, approved: true)
        }
        return (proposed, done)
    }

    /// Aprova candidatas. So aceita caminhos que o PROPRIO app propoe agora; o resto e recusado e nada e gravado (tudo ou nada).
    func approveCandidates(_ paths: [String], lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           env: [String: String] = ProcessInfo.processInfo.environment) throws {
        let allowed = Set(try rootProposals(lock: lock, home: home, env: env).proposed.map(\.path))
        if let bad = paths.first(where: { !allowed.contains($0) }) { throw RootApproval.notACandidate(bad) }
        for p in paths { try approveRoot(path: p, kind: "candidate", tool: Self.toolGuess(for: p, home: home)) }
    }

    /// Aprova um PROJETO (pasta que o usuario escolheu): so o que existe dentro dele (`.claude/skills`, ...) passa a ser lido.
    func approveProject(_ path: String, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let u = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue,
              u.path != "/", u.path != home.resolvingSymlinksInPath().path,
              !(u.path + "/").hasPrefix(lock.skillsDir.resolvingSymlinksInPath().path + "/"),          // nao pode estar DENTRO do deposito
              !(lock.skillsDir.resolvingSymlinksInPath().path + "/").hasPrefix(u.path + "/")             // nem CONTER o deposito (`~/.agents`): o deposito seria lido como "projeto"
        else { throw RootApproval.badProject(path) }
        try approveRoot(path: u.path, kind: "project")
    }
}
