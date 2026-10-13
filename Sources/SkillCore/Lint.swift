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

/// Explicacao em linguagem de gente para cada codigo de aviso: o que e, qual o efeito e o que fazer. Antes a tela mostrava so o codigo
/// (`HEAVY_DESC`) e a cor, sem dizer nada.
public struct IssueGuide: Sendable, Equatable {
    public let title: String      // curto, para coluna/etiqueta
    public let impact: String     // o que acontece na pratica
    public let fix: String        // o que fazer

    public static func guide(_ code: String) -> IssueGuide {
        switch code {
        case "HEAVY_DESC": IssueGuide(title: "Descrição longa", impact: "A descrição (nome + texto) é carregada no contexto de TODA sessão da ferramenta, mesmo sem usar a skill. Acima de 400 caracteres isso custa tokens à toa.", fix: "Encurte o campo description do SKILL.md para dizer só quando usar a skill.")
        case "LONG_DESC": IssueGuide(title: "Descrição acima do limite", impact: "O padrão Agent Skills limita a descrição a 1024 caracteres; algumas ferramentas truncam ou recusam a skill.", fix: "Reduza o campo description do SKILL.md para menos de 1024 caracteres.")
        case "NO_DESCRIPTION": IssueGuide(title: "Sem descrição", impact: "Sem description a ferramenta não sabe quando acionar a skill; na prática ela nunca é usada.", fix: "Acrescente description: no cabeçalho do SKILL.md.")
        case "BAD_NAME": IssueGuide(title: "Nome fora do padrão", impact: "O padrão pede só minúsculas, números e hífen (sem hífen duplo nem nas pontas). Algumas ferramentas recusam outros nomes.", fix: "Renomeie o campo name (e a pasta) para o formato minúsculas-com-hifen.")
        case "NAME_TOO_LONG": IssueGuide(title: "Nome longo demais", impact: "O padrão limita o nome a 64 caracteres.", fix: "Encurte o campo name e o nome da pasta.")
        case "NAME_MISMATCH": IssueGuide(title: "Nome diferente da pasta", impact: "O name do SKILL.md não é o nome da pasta. O npx skills e algumas ferramentas procuram pela pasta e podem não achar a skill.", fix: "Deixe o name igual ao nome da pasta (ou renomeie a pasta).")
        case "YAML_INVALID": IssueGuide(title: "Cabeçalho YAML inválido", impact: "O npx skills usa um leitor de YAML estrito e PULA a skill: ela fica invisível para instalar e atualizar.", fix: "Corrija o cabeçalho do SKILL.md (ex.: ponha aspas em valores com “: ”).")
        case "BROKEN_LINK": IssueGuide(title: "Atalho quebrado", impact: "É um atalho (symlink) para uma pasta que não existe mais; a ferramenta não enxerga a skill.", fix: "Restaure a pasta, reaponte o atalho ou remova o atalho.")
        case "NO_SKILL_MD": IssueGuide(title: "Pasta sem SKILL.md", impact: "Sem SKILL.md a pasta não é uma skill: as ferramentas a ignoram. Pode ser uma pasta interna da própria ferramenta.", fix: "Se for sua, acrescente o SKILL.md ou apague a pasta; se for da ferramenta, ignore.")
        case "SKILL_MD_UNREADABLE": IssueGuide(title: "SKILL.md ilegível", impact: "O arquivo existe mas o app não consegue lê-lo (permissão ou codificação).", fix: "Confira as permissões e salve o arquivo em UTF-8.")
        case "CONTAINER": IssueGuide(title: "Pasta de plugins, não é skill", impact: "Pasta usada pelo sincronizador de plugins para guardar várias skills; não é uma skill em si.", fix: "Nada a fazer: o app só a mostra por estar dentro da pasta global.")
        default: IssueGuide(title: code, impact: "Aviso do app sem explicação cadastrada.", fix: "Veja o detalhe técnico.")
        }
    }

    /// O que a cor/severidade significa.
    public static func severityText(_ s: String) -> String { s == "bad" ? "Problema: a ferramenta pode ignorar ou quebrar a skill." : "Aviso: funciona, mas foge do padrão ou custa contexto." }
}

/// Orcamento de contexto: o que fica SEMPRE carregado por skill e name + description (corpo so ao ativar).
public enum Budget {
    /// Estimativa grosseira (~4 chars/token). Troque por tokenizer real se precisar de precisao.
    public static func tokens(name: String, description: String) -> Int { (name.count + description.count + 8) / 4 }
}
