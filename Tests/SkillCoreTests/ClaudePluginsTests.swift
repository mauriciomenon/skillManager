import Foundation
import Testing
@testable import SkillCore

/// A mesma skill aparecia 4x no Claude: lixeira, fonte de loja e geracoes velhas de plugin sincronizado. So o carregado conta.
@Test func pluginRootsSkipTrashMarketplacesStaleGenerationsAndUninstalled() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("cp-\(UUID().uuidString)/plugins")
    defer { try? FileManager.default.removeItem(at: base.deletingLastPathComponent()) }
    func skills(_ rel: String) throws {
        try FileManager.default.createDirectory(at: base.appendingPathComponent(rel + "/skills/s"), withIntermediateDirectories: true)
    }
    try skills("cache/mkt/good/1.0")            // instalado
    try skills("cache/mkt/old/0.9")             // nao instalado
    try skills("marketplaces/mkt/plugins/good") // fonte da loja
    try skills(".trash/123/abc")                // lixeira
    try skills("synced/b/id1")                  // geracao velha
    try skills("synced/b/id1~g2")               // atual (tem meta)
    try skills("synced/b/id2")                  // sem meta em nenhuma geracao: fica
    try Data("{}".utf8).write(to: base.appendingPathComponent("synced/b/id1~g2.meta.json"))
    let installed = #"{"version":2,"plugins":{"good@mkt":[{"installPath":"\#(base.path)/cache/mkt/good/1.0"}]}}"#
    try Data(installed.utf8).write(to: base.appendingPathComponent("installed_plugins.json"))

    let found = SkillScanner.pluginRoots(under: base).map { String($0.url.path.split(separator: "/plugins/").last ?? "") }.sorted()
    #expect(found == ["cache/mkt/good/1.0/skills", "synced/b/id1~g2/skills", "synced/b/id2/skills"])
}
