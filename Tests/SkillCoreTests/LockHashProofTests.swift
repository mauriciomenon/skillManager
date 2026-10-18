import CryptoKit
import Foundation
import Testing
@testable import SkillCore

/// 17/10 (Linux real + fonte do `skills` 1.7.2): o hash do lock nem sempre e a arvore da pasta. Skill na raiz do repo guarda o
/// SHA do COMMIT; repo com `metadata.json` (que o CLI nao copia) da arvore diferente da copia. A prova recalcula, da listagem do
/// GitHub, a arvore que a copia local deve ter.

private func dir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("lhp-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}
private func write(_ root: URL, _ rel: String, _ s: String) throws {
    let f = root.appendingPathComponent(rel)
    try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(s.utf8).write(to: f)
}
private func blobSHA(_ d: Data) -> String {
    var h = Insecure.SHA1(); h.update(data: Data("blob \(d.count)\u{0}".utf8)); h.update(data: d)
    return h.finalize().map { String(format: "%02x", $0) }.joined()
}
/// Resposta de `git/trees/<sha>?recursive=1` para a pasta `upstream` (so blobs importam; pastas saem dos caminhos).
private func apiTree(_ upstream: URL, extra: [[String: String]] = [], truncated: Bool = false) throws -> Data {
    let fm = FileManager.default
    var nodes: [[String: String]] = extra
    for rel in try fm.subpathsOfDirectory(atPath: upstream.path).sorted() {
        var isDir: ObjCBool = false
        let u = upstream.appendingPathComponent(rel)
        guard fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue else { continue }
        nodes.append(["path": rel, "mode": "100644", "type": "blob", "sha": blobSHA(try Data(contentsOf: u))])
    }
    return try JSONSerialization.data(withJSONObject: ["sha": "x", "truncated": truncated, "tree": nodes])
}

@Test func expectedLocalTreeDropsWhatTheCLIDoesNotCopy() throws {
    let up = dir(), local = dir()
    for root in [up, local] {
        try write(root, "SKILL.md", "---\nname: s\ndescription: d\n---\n"); try write(root, "rules/a.md", "regra")
    }
    try write(up, "metadata.json", "{}"); try write(up, "__pycache__/x.pyc", "x")   // so no upstream: o CLI nao copia
    let localTree = try #require(try GitTree.sha(of: local))
    #expect(try LockHashProof.expectedLocalTree(fromRecursiveTree: apiTree(up)) == .localTree(localTree))
    // sem exclusoes (caso do commit: a listagem e a arvore do commit) da a propria arvore local
    #expect(try LockHashProof.expectedLocalTree(fromRecursiveTree: apiTree(local)) == .localTree(localTree))
    // link no repo (o CLI copia o CONTEUDO do destino) e listagem truncada: sem como provar, nunca "provado"
    let link = ["path": "l", "mode": "120000", "type": "blob", "sha": String(repeating: "a", count: 40)]
    if case .unprovable = try LockHashProof.expectedLocalTree(fromRecursiveTree: apiTree(local, extra: [link])) {} else { Issue.record("link provado") }
    if case .unprovable = try LockHashProof.expectedLocalTree(fromRecursiveTree: apiTree(local, truncated: true)) {} else { Issue.record("truncada provada") }
}

/// Ponta a ponta no banco: a skill do deposito com hash de COMMIT nao e verificada; depois da prova (GitHub falso) passa a ser,
/// sem rede de novo (cache), e a restauracao confere a copia contra a arvore provada.
@Test func provenLockHashMakesCopyVerifiedAndIsCached() async throws {
    let home = dir(), depot = home.appendingPathComponent(".agents/skills"), codex = home.appendingPathComponent(".codex/skills")
    try write(depot.appendingPathComponent("pm"), "SKILL.md", "---\nname: pm\ndescription: d\n---\ncorpo\n")
    let commit = String(repeating: "c", count: 40)
    let snap = LockFile.Snapshot(version: 3, entries: ["pm": #"{"source":"o/pm","sourceType":"github","skillPath":"SKILL.md","skillFolderHash":"\#(commit)"}"#])
    let db = try Database(path: ":memory:")
    func scan() async throws {
        let r = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true), Root(tool: "codex-home", url: codex)])
        try await db.ingest(r.infos, origins: ["pm": "o/pm"], hashes: ["pm": commit], lock: snap, exposures: r.exposures)
    }
    try await scan()
    #expect(try await db.catalog().first { $0.dir == "pm" }?.verified == false)
    let pending = try await db.pendingLockHashProofs()
    #expect(pending.map(\.lockHash) == [commit])

    let body = try apiTree(depot.appendingPathComponent("pm"))
    let calls = Counter()
    let fake: Outdated.Fetch = { req in
        await calls.bump()
        #expect(req.url?.absoluteString == "https://api.github.com/repos/o/pm/git/trees/\(commit)?recursive=1")
        return (body, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    let p = try await db.resolvePendingLockHashProofs(fetch: fake)
    #expect(p.proved == 1 && p.failed.isEmpty)
    try await scan()
    #expect(try await db.catalog().first { $0.dir == "pm" }?.verified == true)
    _ = try await db.resolvePendingLockHashProofs(fetch: fake)                         // ja provado: nao consulta de novo
    #expect(await calls.n == 1)

    // deposito perdeu a pasta, sobrou copia no Codex: a candidata e verificada e o Restore confere contra a arvore provada
    try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: depot.appendingPathComponent("pm"), to: codex.appendingPathComponent("pm"))
    try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("pm-link"), withDestinationURL: depot.appendingPathComponent("pm"))
    let r = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true), Root(tool: "codex-home", url: codex)])
    try await db.ingest(r.infos, origins: ["pm": "o/pm"], hashes: ["pm": commit], lock: snap, exposures: r.exposures, acceptEmpty: true)
    let c = try #require(try await db.restoreCandidates()["pm"]?.first)
    #expect(c.verified)
    #expect(try GitTree.sha(of: Restore.apply(c, depot: depot)) == c.expectedHash)
}

/// Falha passageira (limite, 404) nunca vai para o cache: tenta de novo na proxima vez.
@Test func transientFailureIsNotCached() async throws {
    let fake: Outdated.Fetch = { req in (Data(), HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!) }
    if case .retry = await LockHashProof.resolve(repo: "o/r", lockHash: String(repeating: "a", count: 40), fetch: fake) {} else { Issue.record("404 virou definitivo") }
    // hash que nao e SHA do Git (sha256 do CLI para fonte local): definitivo, sem rede
    #expect(await LockHashProof.resolve(repo: "o/r", lockHash: String(repeating: "b", count: 64), fetch: fake)
            == .done(.unprovable("hash do lock não é SHA do Git (o skills calcula outro hash para fontes que não são do GitHub)")))
}

private actor Counter { var n = 0; func bump() { n += 1 } }
