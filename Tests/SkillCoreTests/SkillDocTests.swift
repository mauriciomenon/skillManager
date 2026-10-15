import Foundation
import Testing
@testable import SkillCore

/// Editar o cabecalho do SKILL.md: troca so a chave pedida, preserva o resto, e o resultado passa no parser estrito.

@Test func setFieldReplacesFoldedDescriptionAndKeepsBody() throws {
    let src = "---\nname: x\ndescription: >\n  linha um\n  linha dois\nlicense: MIT\n---\n# Corpo\ntexto\n"
    let out = try SkillDoc.setField(src, key: "description", value: "Nova: com dois-pontos e \"aspas\"")
    let p = Frontmatter.parse(out)
    #expect(p.fields["description"] == "Nova: com dois-pontos e \"aspas\"")
    #expect(p.fields["license"] == "MIT")
    #expect(p.fields["name"] == "x")
    #expect(p.problems.isEmpty)
    #expect(out.hasSuffix("---\n# Corpo\ntexto\n"))
    #expect(!out.contains("linha dois"))
}

@Test func setFieldInsertsMissingKeyAndCreatesHeader() throws {
    let a = try SkillDoc.setField("---\nname: x\n---\nbody", key: "description", value: "d")
    #expect(a == "---\nname: x\ndescription: \"d\"\n---\nbody")
    let b = try SkillDoc.setField("so corpo\n", key: "name", value: "y")
    #expect(Frontmatter.parse(b).fields["name"] == "y")
    #expect(b.hasSuffix("so corpo\n"))
}

@Test func setFieldKeepsCRLFAndBOMAndRejectsOpenHeader() throws {
    let out = try SkillDoc.setField("\u{FEFF}---\r\nname: a\r\n---\r\nb", key: "name", value: "b")
    #expect(out == "\u{FEFF}---\r\nname: \"b\"\r\n---\r\nb")
    #expect(throws: SkillDoc.EditError.self) { try SkillDoc.setField("---\nname: a\n", key: "name", value: "b") }
}

@Test func bodySearchFindsTextInBodyAndCountsUnreadable() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sb-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
    for d in [a, b] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    try "---\nname: a\ndescription: x\n---\nUse o comando kubectl Apply".write(to: a.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    try "---\nname: b\ndescription: x\n---\nnada".write(to: b.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    let r = SkillDoc.bodyMatches([("A", a.path), ("B", b.path), ("C", root.appendingPathComponent("sumiu").path)], query: "KUBECTL apply")
    #expect(r.hits == ["A"])
    #expect(r.unreadable == 1)
    #expect(SkillDoc.bodyMatches([("A", a.path), ("B", b.path)], query: #"kube\w+ apply"#, regex: true).hits == ["A"])
    #expect(SkillDoc.bodyMatches([("A", a.path)], query: "([", regex: true).hits.isEmpty)
}

@Test func saveWritesEveryCopyWithBackup() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sd-\(UUID().uuidString)")
    let dirs = ["a/skill", "b/skill"].map { root.appendingPathComponent($0) }
    for d in dirs {
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try "---\nname: skill\ndescription: velha\n---\ncorpo".write(to: d.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    }
    let backup = Backup(root: root.appendingPathComponent("bk"))
    let n = try SkillDoc.save(dirs: dirs.map(\.path), key: "description", value: "nova", backup: backup)
    #expect(n == 2)
    for d in dirs { #expect(try SkillDoc.read(dir: d.path).contains("description: \"nova\"")) }
    #expect(try backup.list().count == 2)
}

/// Editar o arquivo inteiro: grava em todas as copias com backup; cabecalho que o skills rejeitaria (ou sem name/description) e recusado ANTES.
@Test func saveWholeWritesAllCopiesAndRefusesBrokenHeader() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sw-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = root.appendingPathComponent("a/x"), b = root.appendingPathComponent("b/x")
    for d in [a, b] {
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try "---\nname: x\ndescription: old\n---\nbody\n".write(to: d.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    }
    let bk = Backup(root: root.appendingPathComponent("bk"))
    let good = "---\nname: x\ndescription: nova\n---\ncorpo novo\n"
    #expect(try SkillDoc.saveWhole(dirs: [a.path, b.path], text: good, backup: bk) == 2)
    #expect(try SkillDoc.read(dir: b.path) == good)
    #expect(throws: SkillDoc.EditError.self) { try SkillDoc.saveWhole(dirs: [a.path], text: "---\nname: x\n---\n", backup: bk) }
    #expect(throws: SkillDoc.EditError.self) { try SkillDoc.saveWhole(dirs: [a.path], text: "---\nname: x\ndescription: a: b: c\n---\n", backup: bk) }
    #expect(try SkillDoc.read(dir: a.path) == good)                   // recusado = nada gravado
    // caca de 15/10: SKILL.md com BOM nunca salvava ("o arquivo mudou"); o BOM fica no arquivo
    try Data([0xEF, 0xBB, 0xBF] + Array("---\nname: x\ndescription: old\n---\n".utf8)).write(to: a.appendingPathComponent("SKILL.md"))
    let opened = try SkillDoc.read(dir: a.path)
    #expect(try SkillDoc.saveWhole(dirs: [a.path], text: opened.replacingOccurrences(of: "old", with: "nova"), original: opened, backup: bk) == 1)
    #expect(try Data(contentsOf: a.appendingPathComponent("SKILL.md")).starts(with: [0xEF, 0xBB, 0xBF]))
}

/// Revisao 4 (Codex): linha solta no cabecalho e recusada; arquivo mudado desde que o editor abriu NAO e sobrescrito.
@Test func saveWholeRefusesLooseHeaderLineAndConcurrentChange() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sw2-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = root.appendingPathComponent("a/x")
    try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
    let orig = "---\nname: x\ndescription: d\n---\n"
    try orig.write(to: a.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    let bk = Backup(root: root.appendingPathComponent("bk"))
    #expect(throws: SkillDoc.EditError.self) { try SkillDoc.saveWhole(dirs: [a.path], text: "---\nname: x\ndescription: valida\nlinha sem dois pontos\n---\n", backup: bk) }
    let mine = "---\nname: x\ndescription: nova\n---\n"
    #expect(throws: SkillDoc.EditError.self) { try SkillDoc.saveWhole(dirs: [a.path], text: mine, original: "outra coisa", backup: bk) }
    #expect(try SkillDoc.read(dir: a.path) == orig)
    #expect(try SkillDoc.saveWhole(dirs: [a.path], text: mine, original: orig, backup: bk) == 1)
}

/// Revisao 5 (Cursor): uma copia em pasta somente leitura = NENHUMA copia muda (antes as primeiras ja tinham sido gravadas).
@Test func saveRefusesBeforeWritingWhenAnyCopyIsReadOnly() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ro-" + UUID().uuidString)
    let a = root.appendingPathComponent("a/x"), b = root.appendingPathComponent("b/x")
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: b.path); try? FileManager.default.removeItem(at: root) }
    let orig = "---\nname: x\ndescription: d\n---\n"
    for d in [a, b] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); try orig.write(to: d.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8) }
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: b.path)
    let bk = Backup(root: root.appendingPathComponent("bk"))
    #expect(throws: SkillDoc.EditError.self) { try SkillDoc.save(dirs: [a.path, b.path], key: "description", value: "nova", backup: bk) }
    #expect(try SkillDoc.read(dir: a.path) == orig)
}
