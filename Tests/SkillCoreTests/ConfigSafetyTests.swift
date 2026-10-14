import Foundation
import Testing
@testable import SkillCore

/// Revisao 8: config de PROJETO que e atalho para fora do projeto (repo malicioso -> dotfile do usuario) nao e editada.
@Test func projectConfigSymlinkOutsideProjectIsRefused() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("cs-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    let proj = base.appendingPathComponent("proj"), outside = base.appendingPathComponent("outside")
    try fm.createDirectory(at: proj, withIntermediateDirectories: true)
    try fm.createDirectory(at: outside, withIntermediateDirectories: true)
    let victim = outside.appendingPathComponent("settings.json")
    try Data("{\"x\": 1}\n".utf8).write(to: victim)
    try fm.createSymbolicLink(at: proj.appendingPathComponent(".gemini"), withDestinationURL: outside)   // a pasta inteira aponta para fora
    let gemini = try #require(ToolConfig.jsonFamily("gemini-cli"))
    #expect(throws: (any Error).self) {
        try ToolConfig.setJSONOff(["pdf"], off: true, family: gemini, home: base, backup: Backup(root: base.appendingPathComponent("bk")), project: proj)
    }
    #expect(try String(contentsOf: victim, encoding: .utf8) == "{\"x\": 1}\n")
}

/// Revisao 8 (Codex P3): religar o ultimo item nao apaga o comentario do anterior.
@Test func removingLastItemKeepsPreviousComment() throws {
    let gemini = try #require(ToolConfig.jsonFamily("gemini-cli"))
    let out = try ToolConfig.editJSONOff(Data("{\"skills\": {\"disabled\": [\"old\" /* nota */, \"pdf\"]}}".utf8), names: ["pdf"], off: false, family: gemini)
    #expect(String(decoding: out, as: UTF8.self) == "{\"skills\": {\"disabled\": [\"old\" /* nota */]}}")
}
