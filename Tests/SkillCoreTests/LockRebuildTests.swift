import Foundation
import Testing
@testable import SkillCore

/// Ciclo E: o lock perdeu entradas; a evidencia lembra. Reconstroi so o que o usuario aprova, so acrescenta, so de pasta que existe.
@Test func lockRebuildAddsOnlyApprovedMissingEntriesAndNeverTouchesExistingOnes() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("sm-rb-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let depot = home.appendingPathComponent(".agents/skills"), lockURL = home.appendingPathComponent(".agents/.skill-lock.json")
    let lock = LockFile(url: lockURL, skillsDir: depot), backup = Backup(root: home.appendingPathComponent("bk"))
    for n in ["a", "b", "c"] {
        let d = depot.appendingPathComponent(n); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("---\nname: \(n)\ndescription: d\n---\n".utf8).write(to: d.appendingPathComponent("SKILL.md"))
    }
    let hb = try #require(try GitTree.sha(of: depot.appendingPathComponent("b")))
    let entries: [String: String] = [
        "a": #"{"extra":"campo-desconhecido","skillFolderHash":"x","source":"o/a"}"#,
        "b": #"{"skillFolderHash":"\#(hb)","source":"o/b"}"#,
        "c": #"{"skillFolderHash":"bogus","source":"o/c"}"#,
        "d": #"{"skillFolderHash":"y","source":"o/d"}"#,                      // evidencia de skill cuja pasta SUMIU
    ]
    // lock saudavel com tudo: a evidencia guarda as 4 entradas
    func write(_ keys: [String]) throws {
        let skills = keys.map { #""\#($0)":\#(entries[$0]!)"# }.joined(separator: ",")
        try fm.createDirectory(at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":3,"skills":{\#(skills)}}"#.utf8).write(to: lockURL)
    }
    try write(["a", "b", "c", "d"])
    let db = try Database(path: ":memory:")
    let r = SkillScanner.inspect([Root(tool: "agents", url: depot, required: true)])
    try await db.ingest(r.infos, origins: [:], lock: try lock.snapshot(), exposures: r.exposures)

    // o lock "perde" tudo menos `a` (valido, mas encolheu)
    try write(["a"])
    let plan = try #require(try await db.lockRebuildPlan(lock: lock))
    #expect(plan.base == .merge && plan.existing == 1 && plan.add.map(\.name) == ["b", "c"])
    #expect(plan.add.first { $0.name == "b" }?.hash == .matches && plan.add.first { $0.name == "c" }?.hash == .differs)
    #expect(plan.skipped.keys.sorted() == ["d"])                              // sem pasta no deposito: nao entra

    // aprovacao parcial: so `b`. Nada alem do aprovado entra; a entrada existente fica intacta (inclusive campo desconhecido)
    let approved = LockRebuildPlan(base: plan.base, existing: plan.existing, add: plan.add.filter { $0.name == "b" }, skipped: [:])
    // a evidencia mudou DEPOIS da confirmacao (origem trocada): grava o que o usuario VIU ou nada
    let orig = try #require(try await db.query("SELECT entry_json FROM lock_evidence WHERE name='b'").first?["entry_json"]?.string)
    try await db.exec("UPDATE lock_evidence SET entry_json=? WHERE name='b'", [.text(#"{"skillFolderHash":"\#(hb)","source":"evil/b"}"#)])
    await #expect(throws: LockRebuildError.changedSincePlan) { try await db.applyLockRebuild(approved, lock: lock, backup: backup) }
    #expect(Set(try lock.entries().keys) == ["a"])                            // nada gravado
    try await db.exec("UPDATE lock_evidence SET entry_json=? WHERE name='b'", [.text(orig)])

    let added = try await db.applyLockRebuild(approved, lock: lock, backup: backup)
    #expect(added == ["b"])
    let after = try lock.entries()
    #expect(Set(after.keys) == ["a", "b"] && after["a"]?["extra"] as? String == "campo-desconhecido" && after["b"]?["source"] as? String == "o/b")
    let valid = LockFile.isValidLock(try Data(contentsOf: lockURL)), backups = try backup.list()
    #expect(valid && !backups.isEmpty)                                         // lock valido e backup feito antes de escrever
    let hist = try await db.recoveries().first { $0["kind"]?.string == "lock-rebuild" }
    #expect(hist?["result"]?.string == "ok" && hist?["after_state"]?.string == "2")
    // aprovar de novo o que ja entrou: o plano mudou -> recusa em vez de duplicar
    await #expect(throws: LockRebuildError.self) { try await db.applyLockRebuild(approved, lock: lock, backup: backup) }
    await #expect(throws: LockRebuildError.nothingApproved) { try await db.applyLockRebuild(LockRebuildPlan(base: .merge, existing: 2, add: [], skipped: [:]), lock: lock, backup: backup) }

    // lock AUSENTE: cria sem sobrescrever; se um lock aparecer entre o plano e a aplicacao, recusa
    try fm.removeItem(at: lockURL)
    let create = try #require(try await db.lockRebuildPlan(lock: lock))
    #expect(create.base == .create && create.existing == 0 && create.add.map(\.name) == ["a", "b", "c"])
    try write(["a"])                                                           // outro processo criou o lock
    await #expect(throws: LockRebuildError.changedSincePlan) { try await db.applyLockRebuild(create, lock: lock, backup: backup) }
    #expect(Set(try lock.entries().keys) == ["a"])                             // intocado

    // lock invalido: nao se reconstrui (restaura-se backup verificado)
    try Data("{lixo".utf8).write(to: lockURL)
    let none = try await db.lockRebuildPlan(lock: lock)
    #expect(none == nil)
}
