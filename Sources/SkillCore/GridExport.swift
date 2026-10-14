import Foundation

/// Exporta a grade skill x ferramenta (linhas e colunas que estao NA TELA) em txt, csv, xls ou json. Puro: devolve os bytes.
/// xls = "XML Spreadsheet 2003" (o Excel e o Numbers abrem; o Excel avisa que a extensao nao bate com o formato).
/// CSV/XLS: celula que comeca com = + - @ ganha um apostrofo na frente (nome de skill nao vira formula ao abrir na planilha).
public enum GridExport {
    public enum Format: String, CaseIterable, Sendable { case txt, csv, xls, json }

    public static func label(_ c: ToolGrid.Cell) -> String {
        switch c {
        case .active: "ligada"
        case .configOff: "desligada na config"
        case .misplaced: "fora da restrição"
        case .absent: ""
        }
    }

    public static func render(_ items: [CatalogItem], tools: [String], as format: Format) throws -> Data {
        let header = ["skill", "origem"] + tools
        let rows = items.map { i in [i.name, i.provenanceLabel] + tools.map { label(ToolGrid.cell(i, $0)) } }
        switch format {
        case .txt:
            let lines = items.map { i in
                let on = tools.filter { ToolGrid.cell(i, $0) != .absent }.map { t in
                    let c = ToolGrid.cell(i, t)
                    return c == .active ? t : "\(t) (\(label(c)))"
                }
                return "\(i.name): " + (on.isEmpty ? "nenhuma ferramenta" : on.joined(separator: ", "))
            }
            return Data((lines.joined(separator: "\n") + "\n").utf8)
        case .csv:
            func field(_ s: String) -> String {
                let safe = guardFormula(s)
                return safe.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
            }
            return Data((([header] + rows).map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n").utf8)
        case .json:
            let objs = items.map { i -> [String: Any] in
                var tools2: [String: String] = [:]
                for t in tools where ToolGrid.cell(i, t) != .absent { tools2[t] = label(ToolGrid.cell(i, t)) }
                return ["skill": i.name, "origem": i.provenanceLabel, "caminho": i.key, "ferramentas": tools2]
            }
            return try JSONSerialization.data(withJSONObject: objs, options: [.prettyPrinted, .sortedKeys])
        case .xls:
            func cell(_ s: String) -> String { "<Cell><Data ss:Type=\"String\">\(xmlEscape(guardFormula(s)))</Data></Cell>" }
            let body = ([header] + rows).map { "<Row>" + $0.map(cell).joined() + "</Row>" }.joined(separator: "\n")
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <?mso-application progid="Excel.Sheet"?>
            <Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">
            <Worksheet ss:Name="Skills"><Table>
            \(body)
            </Table></Worksheet></Workbook>

            """
            return Data(xml.utf8)
        }
    }

    /// OWASP (CSV injection): celula que comeca com = + - @ TAB ou CR vira formula em Excel/Numbers/LibreOffice. Espacos na frente
    /// nao protegem (alguns leitores aparam). Prefixa apostrofo.
    static func guardFormula(_ s: String) -> String {
        guard let first = s.drop(while: { $0 == " " }).first else { return s }
        return "=+-@\t\r".contains(first) ? "'" + s : s
    }

    static func xmlEscape(_ s: String) -> String {
        // XML 1.0 proibe controles (exceto TAB/LF/CR): um nome com ESC invalidava o XLS inteiro
        let clean = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" || $0 == "\n" || $0 == "\r" }))
        return clean.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
