import Foundation
import Testing
@testable import SkillCore

private let h1 = String(repeating: "a", count: 40), h2 = String(repeating: "b", count: 40), h3 = String(repeating: "c", count: 40)

/// So entra o que da para checar como o `skills update`: GitHub `dono/repo` valido, skillPath e tree SHA. O resto diz por que.
@Test func outdatedEntriesKeepOnlyCheckableGitHubSkills() {
    let lock: [String: [String: Any]] = [
        "x": ["sourceType": "github", "source": "o/r", "skillPath": "skills/x/SKILL.md", "skillFolderHash": h1],
        "root": ["sourceType": "github", "source": "o/solo", "skillPath": "SKILL.md", "skillFolderHash": h1, "ref": "v2"],
        "local": ["sourceType": "local", "source": "/tmp/x", "skillPath": "SKILL.md", "skillFolderHash": h1],
        "evil": ["sourceType": "github", "source": "o/../../user", "skillPath": "SKILL.md", "skillFolderHash": h1],
        "hashy": ["sourceType": "github", "source": "o/r", "skillPath": "a/SKILL.md", "skillFolderHash": "sha256-xyz"],
    ]
    let (check, skipped) = Outdated.entries(lock)
    #expect(check.map(\.name) == ["root", "x"])
    #expect(check.first { $0.name == "x" }?.folder == "skills/x" && check.first { $0.name == "root" }?.folder == "")
    #expect(check.first { $0.name == "root" }?.ref == "v2")
    #expect(Set(skipped.keys) == ["local", "evil", "hashy"])
}

@Test func outdatedCheckComparesTreeShaFallsBackToMainAndStopsAtRateLimit() async throws {
    let tree = #"{"sha":"\#(h3)","truncated":false,"tree":[{"path":"skills/x","type":"tree","sha":"\#(h1)"},{"path":"skills/y","type":"tree","sha":"\#(h3)"}]}"#
    actor Calls { var urls: [String] = []; var auth = false; func add(_ r: URLRequest) { urls.append(r.url!.absoluteString); if r.value(forHTTPHeaderField: "Authorization") != nil { auth = true } } }
    let calls = Calls()
    let fetch: Outdated.Fetch = { req in
        await calls.add(req)
        let u = req.url!.absoluteString
        func resp(_ code: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse { HTTPURLResponse(url: req.url!, statusCode: code, httpVersion: nil, headerFields: headers)! }
        if u.contains("/a/r/git/trees/HEAD") { return (Data(), resp(404)) }          // HEAD falha: tenta main, como o upstream
        if u.contains("/a/r/git/trees/main") { return (Data(tree.utf8), resp(200)) }
        if u.contains("/b/r/") { return (Data(), resp(403, ["x-ratelimit-remaining": "0"])) }
        Issue.record("não devia consultar depois do limite: \(u)"); return (Data(), resp(500))
    }
    let es = [
        Outdated.Entry(name: "x", repo: "a/r", ref: nil, folder: "skills/x", lockHash: h1),
        Outdated.Entry(name: "y", repo: "a/r", ref: nil, folder: "skills/y", lockHash: h2),
        Outdated.Entry(name: "z", repo: "a/r", ref: nil, folder: "skills/z", lockHash: h1),
        Outdated.Entry(name: "w", repo: "b/r", ref: "v1", folder: "w", lockHash: h1),
        Outdated.Entry(name: "v", repo: "c/r", ref: nil, folder: "v", lockHash: h1),
    ]
    let s = await Outdated.check(es, fetch: fetch)
    #expect(s["x"] == .current)
    #expect(s["y"] == .outdated(remote: h3))
    if case .unknown = s["z"] {} else { Issue.record("pasta sumida tem de ser desconhecida, nao em dia") }
    if case .unknown(let why) = s["w"] { #expect(why.contains("limite")) } else { Issue.record("403 de limite tem de ser desconhecida") }
    if case .unknown(let why) = s["v"] { #expect(why.contains("limite")) } else { Issue.record("depois do limite nao consulta mais") }
    #expect(await calls.urls.count == 3)          // HEAD + main de a/r, 1 de b/r; c/r nem foi consultado
    #expect(await calls.auth == false)            // nunca manda token
}

/// Depois do `skills update`: a atualizada vira em dia sem nova consulta; lock mexido de outro jeito vira "verifique de novo".
@Test func outdatedReconcileAfterUpdateWithoutNetwork() {
    let r: [String: Outdated.Status] = ["a": .outdated(remote: h2), "b": .outdated(remote: h2), "c": .current, "d": .current, "e": .current]
    let before = ["a": h1, "b": h1, "c": h1, "d": h1, "e": h1]
    let after = ["a": h2, "b": h3, "c": h1, "d": h3]                    // a atualizou; b mudou para outra; c igual; d mudou; e saiu
    let x = Outdated.reconcile(r, before: before, after: after)
    #expect(x["a"] == .current && x["c"] == .current)
    for n in ["b", "d", "e"] { if case .unknown = x[n] {} else { Issue.record("\(n) devia pedir nova verificação") } }
}

@Test func outdatedRefIsEncodedAndTruncatedTreeIsNotMissing() throws {
    #expect(Outdated.request(repo: "o/r", ref: "feat/x?y")?.url?.absoluteString == "https://api.github.com/repos/o/r/git/trees/feat%2Fx%3Fy?recursive=1")
    #expect(Outdated.request(repo: "o/r/../x", ref: "main") == nil)
    let truncated = Data(#"{"sha":"\#(h1)","truncated":true,"tree":[]}"#.utf8)
    #expect(throws: (any Error).self) { try Outdated.hash(inTree: truncated, folder: "a") }
}
