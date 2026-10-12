import Foundation
import Testing
@testable import SkillCore

/// `.clawness` e uma skill real (o caso "so Claude"): ponto inicial vale para nome de skill; `-`, `..`, `./x` e staging do app nao.
@Test func leadingDotNamesWorkForSkillsButNeverForOptionsPathsOrStaging() throws {
    #expect(Restore.safeName(".clawness") && Restore.safeName("a.b") && Restore.safeName("x"))
    #expect(!Restore.safeName(".") && !Restore.safeName("..") && !Restore.safeName(".sm-restore-1") && !Restore.safeName(".tmp-x") && !Restore.safeName(".restore-x") && !Restore.safeName("a/b") && !Restore.safeName("-x"))
    #expect(try SkillsCommands.update(names: [".clawness"]).argv.suffix(1) == [".clawness"])
    #expect(try SkillsCommands.remove(names: [".clawness"]).expectedRemovals == 1)
    for bad in ["-rf", ".", "..", "a/../b", "--help"] { #expect(throws: SkillsCommands.Invalid.self) { try SkillsCommands.update(names: [bad]) } }
    #expect(throws: SkillsCommands.Invalid.self) { try SkillsCommands.add(source: "./local") }             // fonte nunca relativa ao cwd
    #expect(try SkillsCommands.add(source: "obra/superpowers").argv.contains("obra/superpowers"))
}

@Test func staleStagingFromACrashedRestoreIsCleanedButNothingElseIsTouched() throws {
    let fm = FileManager.default
    let parent = fm.temporaryDirectory.appendingPathComponent("sm-stale-\(UUID().uuidString)"); try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: parent) }
    for n in [".sm-restore-old", ".sm-restore-new", "minha-pasta", ".sm-other"] { try fm.createDirectory(at: parent.appendingPathComponent(n), withIntermediateDirectories: true) }
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: parent.appendingPathComponent(".sm-restore-old").path)
    Restore.cleanStaleStaging(in: parent)
    let left = Set(try fm.contentsOfDirectory(atPath: parent.path))
    #expect(left == [".sm-restore-new", "minha-pasta", ".sm-other"])     // so a sobra antiga com o prefixo certo some
}
