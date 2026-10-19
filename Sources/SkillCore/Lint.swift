import Foundation

/// Regras de convencao (Agent Skills): nome 1-64, [a-z0-9-], sem hifen nas pontas/duplo, igual a pasta;
/// descricao obrigatoria e <= 1024. Limites ajustaveis para acompanhar mudancas da spec.
public struct Lint: Sendable, Equatable {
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

/// Limites do lint escolhidos pelo usuario (STATUS 8: convencoes configuraveis), guardados nos ajustes do banco. Valor ausente = padrao
/// do Agent Skills; valor gravado fora da faixa NAO e usado em silencio: `lintRules` lanca (o scan segue com o padrao e a UI avisa).
public extension Database {
    enum LintRulesError: Error, Equatable { case invalid(String) }
    static let lintKeys = (name: "lint_max_name", desc: "lint_max_description", heavy: "lint_heavy_description")

    /// Faixas aceitas: nome 1...256, descricao 1...10000, "longa" 1...descricao (a descricao longa e aviso antes do limite).
    static func validate(_ l: Lint) throws {
        guard (1...256).contains(l.maxName) else { throw LintRulesError.invalid("nome: 1 a 256 caracteres") }
        guard (1...10_000).contains(l.maxDescription) else { throw LintRulesError.invalid("descrição: 1 a 10000 caracteres") }
        guard (1...l.maxDescription).contains(l.heavyDescription) else { throw LintRulesError.invalid("descrição longa: entre 1 e o limite da descrição") }
    }

    func lintRules() throws -> Lint {
        var l = Lint()
        func read(_ k: String) throws -> Int? {
            guard let s = try setting(k), !s.isEmpty else { return nil }
            guard let n = Int(s) else { throw LintRulesError.invalid("\(k) = \(s)") }
            return n
        }
        if let n = try read(Self.lintKeys.name) { l.maxName = n }
        if let n = try read(Self.lintKeys.desc) { l.maxDescription = n }
        if let n = try read(Self.lintKeys.heavy) { l.heavyDescription = n }
        try Self.validate(l)
        return l
    }

    func setLintRules(_ l: Lint) throws {
        try Self.validate(l)
        try transaction {   // os tres juntos: falha no meio nao deixa um conjunto misturado (e possivelmente invalido)
            try set(Self.lintKeys.name, "\(l.maxName)")
            try set(Self.lintKeys.desc, "\(l.maxDescription)")
            try set(Self.lintKeys.heavy, "\(l.heavyDescription)")
        }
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
        case "HEAVY_DESC": IssueGuide(title: "Descrição longa", impact: "A descrição (nome + texto) é carregada no contexto de TODA sessão da ferramenta, mesmo sem usar a skill. Acima do limite de “descrição longa” (padrão 400 caracteres, ajustável na aba Saúde) isso custa tokens à toa.", fix: "Encurte o campo description do SKILL.md para dizer só quando usar a skill.")
        case "LONG_DESC": IssueGuide(title: "Descrição acima do limite", impact: "O padrão Agent Skills limita a descrição a 1024 caracteres; algumas ferramentas truncam ou recusam a skill.", fix: "Reduza o campo description do SKILL.md para caber no limite (padrão 1024 caracteres).")
        case "NO_DESCRIPTION": IssueGuide(title: "Sem descrição", impact: "Sem description a ferramenta não sabe quando acionar a skill; na prática ela nunca é usada.", fix: "Acrescente description: no cabeçalho do SKILL.md.")
        case "BAD_NAME": IssueGuide(title: "Nome fora do padrão", impact: "O padrão pede só minúsculas, números e hífen (sem hífen duplo nem nas pontas). Algumas ferramentas recusam outros nomes.", fix: "Renomeie o campo name (e a pasta) para o formato minúsculas-com-hifen.")
        case "NAME_TOO_LONG": IssueGuide(title: "Nome longo demais", impact: "O padrão limita o nome a 64 caracteres.", fix: "Encurte o campo name e o nome da pasta.")
        case "NAME_MISMATCH": IssueGuide(title: "Nome diferente da pasta", impact: "O name do SKILL.md não é o nome da pasta. O npx skills e algumas ferramentas procuram pela pasta e podem não achar a skill.", fix: "Deixe o name igual ao nome da pasta (ou renomeie a pasta).")
        case "YAML_INVALID": IssueGuide(title: "Cabeçalho YAML inválido", impact: "O npx skills usa um leitor de YAML estrito e PULA a skill: ela fica invisível para instalar e atualizar.", fix: "Corrija o cabeçalho do SKILL.md (ex.: ponha aspas em valores com “: ”).")
        case "BROKEN_LINK": IssueGuide(title: "Atalho quebrado", impact: "É um atalho (symlink) para uma pasta que não existe mais; a ferramenta não enxerga a skill.", fix: "Restaure a pasta, reaponte o atalho ou remova o atalho.")
        case "NO_SKILL_MD": IssueGuide(title: "Pasta sem SKILL.md", impact: "Sem SKILL.md a pasta não é uma skill: as ferramentas a ignoram. Pode ser uma pasta interna da própria ferramenta.", fix: "Se for sua, acrescente o SKILL.md ou apague a pasta; se for da ferramenta, ignore.")
        case "SKILL_MD_UNREADABLE": IssueGuide(title: "SKILL.md ilegível", impact: "O arquivo (ou a pasta da skill) existe mas o app não consegue lê-lo (permissão ou codificação).", fix: "Confira as permissões da pasta e do arquivo e salve-o em UTF-8.")
        case "CONTAINER": IssueGuide(title: "Pasta de plugins, não é skill", impact: "Pasta usada pelo sincronizador de plugins para guardar várias skills; não é uma skill em si.", fix: "Nada a fazer: o app só a mostra por estar dentro da pasta global.")
        default: IssueGuide(title: code, impact: "Aviso do app sem explicação cadastrada.", fix: "Veja o detalhe técnico.")
        }
    }

    /// O que o APP faz por este tipo de problema (o `fix` acima diz o que VOCE pode fazer).
    public enum AppFix: String, Sendable { case useFolderName, editDescription, links, manual }
    public static func appFix(_ code: String) -> AppFix {
        switch code {
        case "NAME_MISMATCH": .useFolderName
        case "HEAVY_DESC", "LONG_DESC", "NO_DESCRIPTION": .editDescription
        case "BROKEN_LINK": .links
        default: .manual
        }
    }
    /// Frase curta para a tela: o que acontece ao clicar (ou por que o app nao corrige sozinho).
    public static func appDoes(_ code: String) -> String {
        switch appFix(code) {
        case .useFolderName: "O app grava name = nome da pasta no SKILL.md (backup antes, em todas as cópias idênticas). Só em lote quando o nome da pasta já está no padrão e a skill não é de plugin (a atualização do plugin desfaria)."
        case .editDescription: "O app abre o SKILL.md para você reescrever a descrição (texto é decisão sua: o app não resume sozinho). Grava com backup."
        case .links: "O app propõe reapontar o atalho para a pasta global (se a skill existe lá) ou removê-lo (se não existe em lugar nenhum). Você revisa e aprova; dá para desfazer."
        case .manual:
            switch code {
            case "CONTAINER": "Nada a fazer: não é uma skill."
            case "NO_SKILL_MD": "O app não apaga nem cria arquivos aqui: mostra a pasta no Finder para você decidir (pode ser pasta interna da ferramenta)."
            case "YAML_INVALID", "SKILL_MD_UNREADABLE": "O app não reescreve um cabeçalho que não consegue ler: abre o SKILL.md para você corrigir."
            default: "O app só mostra; a correção é manual (nome do arquivo e pasta)."
            }
        }
    }

    /// Nome da pasta pode virar o `name` em LOTE: no padrao (minusculas-com-hifen, ate 64) e skill que nao e de plugin.
    public static func folderNameFixable(_ i: CatalogItem) -> Bool {
        i.kind != .plugin && !i.broken && i.dir.count <= 64 && i.dir.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    /// MESMO nome de pasta com CONTEUDO diferente (hashes distintos) entre itens do inventario: cada ferramenta pode estar usando
    /// uma versao diferente da "mesma" skill. Plugins ficam de fora (nome repetido entre plugins e normal). Itens sem hash nao contam.
    public static func sameNameDifferentContent(_ items: [CatalogItem]) -> [(name: String, items: [CatalogItem])] {
        Dictionary(grouping: items.filter { $0.kind != .plugin && !$0.broken && $0.contentHash != nil }, by: \.dir)
            .filter { Set($0.value.compactMap(\.contentHash)).count > 1 }
            .map { (name: $0.key, items: $0.value) }
            .sorted { $0.name < $1.name }
    }

    /// Outras versoes de `item` (mesma pasta, conteudo diferente) no inventario, para o detalhe avisar com discricao onde estao.
    public static func otherVersions(of item: CatalogItem, in items: [CatalogItem]) -> [CatalogItem] {
        guard item.kind != .plugin, !item.broken, let h = item.contentHash else { return [] }
        return items.filter { $0.dir == item.dir && $0.kind != .plugin && !$0.broken && $0.contentHash != nil && $0.contentHash != h }
    }

    /// Skills agrupadas pelo problema PRINCIPAL (o mais grave), do grupo maior ao menor; grupos "bad" primeiro.
    public static func groups(_ items: [CatalogItem]) -> [(code: String, items: [CatalogItem])] {
        Dictionary(grouping: items.filter { $0.topIssue != nil }, by: { $0.topIssue! })
            .map { (code: $0.key, items: $0.value) }
            .sorted { ($0.items.first?.health == .bad ? 0 : 1, -$0.items.count, $0.code) < ($1.items.first?.health == .bad ? 0 : 1, -$1.items.count, $1.code) }
    }

    /// O que a cor/severidade significa.
    public static func severityText(_ s: String) -> String { s == "bad" ? "Problema: a ferramenta pode ignorar ou quebrar a skill." : "Aviso: funciona, mas foge do padrão ou custa contexto." }
}

/// Orcamento de contexto: o que fica SEMPRE carregado por skill e name + description (corpo so ao ativar).
public enum Budget {
    /// Estimativa grosseira (~4 chars/token). Troque por tokenizer real se precisar de precisao.
    public static func tokens(name: String, description: String) -> Int { (name.count + description.count + 8) / 4 }

    /// Peso de UMA ferramenta: so as skills que ela carrega de fato (`activeHarnesses`; desligada na config nao pesa; atalho
    /// quebrado nao carrega). `contextTokens` ja e por skill.
    public static func total(_ items: [CatalogItem], tool: String) -> Int {
        items.reduce(0) { $0 + (($1.activeHarnesses.contains(tool) && !$1.broken) ? tokens(name: $1.name, description: $1.description) : 0) }
    }

    /// Ferramentas acima do limite que o usuario definiu (limite <= 0 = sem limite), da que mais passa para a que menos.
    public static func overLimit(_ items: [CatalogItem], limits: [String: Int]) -> [(tool: String, total: Int, limit: Int)] {
        limits.compactMap { t, l in
            guard l > 0 else { return nil }
            let tot = total(items, tool: t)
            return tot > l ? (t, tot, l) : nil
        }.sorted { ($0.total - $0.limit, $0.tool) > ($1.total - $1.limit, $1.tool) }
    }
}
