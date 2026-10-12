import Foundation

/// Regras de convencao (Agent Skills): nome 1-64, [a-z0-9-], sem hifen nas pontas/duplo, igual a pasta;
/// descricao obrigatoria e <= 1024. Limites ajustaveis para acompanhar mudancas da spec.
public struct Lint: Sendable {
    public var maxName = 64
    public var maxDescription = 1024
    /// Descricao acima disso e "boa demais pra ser barata": pesa no contexto de toda sessao.
    public var heavyDescription = 400

    public init() {}

    public func check(name: String, dirName: String, description: String) -> [Issue] {
        var r: [Issue] = []
        if name.count > maxName { r.append(Issue(code: "NAME_TOO_LONG", severity: .bad, detail: "\(name.count)>\(maxName)")) }
        if name.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) == nil {
            r.append(Issue(code: "BAD_NAME", severity: .warn, detail: name))
        }
        if name != dirName { r.append(Issue(code: "NAME_MISMATCH", severity: .warn, detail: "\(name) != \(dirName)")) }
        if description.isEmpty { r.append(Issue(code: "NO_DESCRIPTION", severity: .bad, detail: "")) }
        if description.count > maxDescription { r.append(Issue(code: "LONG_DESC", severity: .bad, detail: "\(description.count)>\(maxDescription)")) }
        else if description.count > heavyDescription { r.append(Issue(code: "HEAVY_DESC", severity: .warn, detail: "\(description.count) chars")) }
        return r
    }

    /// bad se qualquer issue bad; warn se houver warn; senao ok.
    public static func health(_ issues: [Issue]) -> String {
        issues.contains { $0.severity == .bad } ? "bad" : issues.isEmpty ? "ok" : "warn"
    }
}

/// Orcamento de contexto: o que fica SEMPRE carregado por skill e name + description (corpo so ao ativar).
public enum Budget {
    /// Estimativa grosseira (~4 chars/token). Troque por tokenizer real se precisar de precisao.
    public static func tokens(name: String, description: String) -> Int { (name.count + description.count + 8) / 4 }
}
