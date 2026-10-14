import Foundation
import Testing
@testable import SkillCore

private func item(_ n: String, tools: [String]) -> CatalogItem {
    var i = CatalogItem(key: "/d/\(n)", name: n, kind: .pure, origin: nil, originInherited: false, verified: false, theme: nil, description: "",
                        health: .ok, tools: tools, copies: 1, broken: false, restrictedTo: nil)
    i.dir = n
    return i
}

/// Os 4 formatos saem com as mesmas linhas/colunas; CSV escapa virgula/aspas e neutraliza formula; XLS escapa XML; JSON e valido.
@Test func gridExportAllFormats() throws {
    var off = item("=cmd|calc", tools: ["agents", "claude-code", "bob"]); off.configOff = ["claude-code"]
    let items = [item("a, \"b\"", tools: ["agents", "bob"]), off]
    let tools = ["bob", "claude-code"]

    let csv = String(decoding: try GridExport.render(items, tools: tools, as: .csv), as: UTF8.self)
    #expect(csv.hasPrefix("skill,origem,bob,claude-code\r\n"))
    #expect(csv.contains("\"a, \"\"b\"\"\",origem desconhecida,ligada,\r\n"))
    #expect(csv.contains("'=cmd|calc,origem desconhecida,ligada,desligada na config"))

    // OWASP: TAB, CR e espaco antes do sinal tambem viram formula
    for bad in ["\t=1+1", "\r=1+1", "  =cmd", "+1", "-1", "@SUM(A1)"] { #expect(GridExport.guardFormula(bad).hasPrefix("'"), "\(bad.debugDescription)") }
    #expect(GridExport.guardFormula("normal-skill") == "normal-skill" && GridExport.guardFormula("") == "")

    let txt = String(decoding: try GridExport.render(items, tools: tools, as: .txt), as: UTF8.self)
    #expect(txt.contains("=cmd|calc: bob, claude-code (desligada na config)"))

    let json = try JSONSerialization.jsonObject(with: GridExport.render(items, tools: tools, as: .json)) as? [[String: Any]]
    #expect(json?.count == 2 && (json?[1]["ferramentas"] as? [String: String]) == ["bob": "ligada", "claude-code": "desligada na config"])

    let xls = String(decoding: try GridExport.render(items, tools: tools, as: .xls), as: UTF8.self)
    #expect(xls.contains("<Data ss:Type=\"String\">a, &quot;b&quot;</Data>") && xls.contains("'=cmd|calc"))
    #expect(xls.components(separatedBy: "<Row>").count == 4)   // cabecalho + 2 linhas
}
