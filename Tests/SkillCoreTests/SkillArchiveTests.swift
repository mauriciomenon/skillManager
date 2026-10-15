import Foundation
import Testing
@testable import SkillCore

private func setup() throws -> (base: URL, lock: LockFile) {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("sa-\(UUID().uuidString)")
    let skills = base.appendingPathComponent("skills")
    for (n, body) in [("a", "---\nname: a\ndescription: faz a\n---\ncorpo"), ("big", "---\nname: big\ndescription: grande\n---\n" + String(repeating: "x", count: SkillArchive.maxText))] {
        try fm.createDirectory(at: skills.appendingPathComponent(n), withIntermediateDirectories: true)
        try Data(body.utf8).write(to: skills.appendingPathComponent("\(n)/SKILL.md"))
        try Data("outro".utf8).write(to: skills.appendingPathComponent("\(n)/extra.txt"))
    }
    let lock = base.appendingPathComponent("l.json")
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a","sourceUrl":"https://x/o/a","skillPath":"skills/a/SKILL.md","skillFolderHash":"h1"},"big":{"source":"o/big"}}}"#.utf8).write(to: lock)
    return (base, LockFile(url: lock, skillsDir: skills))
}

/// Registro com os campos do lock e o texto do SKILL.md; acima do teto so metadados.
@Test func archiveRecordsLockFieldsAndRespectsCap() throws {
    let (base, lf) = try setup()
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("arch")
    let files = try SkillArchive.save(["a", "big"], op: "update", lock: lf, root: root)
    #expect(files.count == 2)
    let a = try #require(try SkillArchive.list("a", root: root).first?.record)
    #expect(a.source == "o/a" && a.sourceUrl == "https://x/o/a" && a.skillPath == "skills/a/SKILL.md" && a.skillFolderHash == "h1")
    #expect(a.description == "faz a" && a.skillMD?.hasSuffix("corpo") == true && a.contentHash != nil && a.op == "update")
    let big = try #require(try SkillArchive.list("big", root: root).first?.record)
    #expect(big.skillMD == nil && big.skillMDBytes! > SkillArchive.maxText && big.note != nil && big.source == "o/big")
    #expect(throws: (any Error).self) { try SkillArchive.save(["../x"], op: "remove", lock: lf, root: root) }   // nome nunca sai da pasta
}
