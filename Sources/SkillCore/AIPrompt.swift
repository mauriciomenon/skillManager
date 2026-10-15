import Foundation

/// Prompt em Markdown para o usuario colar na IA dele (melhorar, corrigir ou avaliar apagar uma skill). Funcao pura: o app so
/// copia/salva o texto; nunca o envia a lugar nenhum nem age sobre a resposta.
public enum AIPrompt {
    public static let maxText = 64 * 1024

    public enum Kind: String, CaseIterable, Sendable {
        case improve, fix, delete
        public var menuLabel: String {
            switch self { case .improve: "Melhorar a skill…"; case .fix: "Corrigir a skill…"; case .delete: "Apagar a skill…" }
        }
    }

    public static func build(_ kind: Kind, item: CatalogItem, issues: [(code: String, severity: String, detail: String)], skillMD: String?) -> String {
        var o: [String] = []
        switch kind {
        case .improve:
            o.append("# Melhorar a skill `\(item.name)`")
            o.append("""
            Você é revisor de Agent Skills (padrão SKILL.md). Melhore esta skill e devolva o SKILL.md completo, pronto para salvar:
            - **description**: deixe claro QUANDO acionar a skill (gatilhos concretos, palavras que o usuário diria), em uma ou duas frases, até 1024 caracteres. Ela é carregada em toda sessão: corte o que não ajuda a decidir.
            - **name**: só minúsculas, números e hífen, até 64 caracteres, igual ao nome da pasta (`\(item.dir.isEmpty ? item.name : item.dir)`).
            - **corpo**: instruções claras e diretas, passos na ordem em que são feitos, sem repetição; detalhes longos podem ir para arquivos de referência citados.
            - Cabeçalho YAML válido para um leitor estrito (valores com “: ” entre aspas).
            Explique em poucas linhas o que mudou e por quê.
            """)
        case .fix:
            o.append("# Corrigir a skill `\(item.name)`")
            o.append("O SkillManager encontrou os problemas abaixo nesta skill. Corrija cada um e devolva o SKILL.md completo, pronto para salvar. Não mude o que não for necessário para a correção.")
            if issues.isEmpty { o.append("(O app não registrou nenhum problema; revise o cabeçalho e a descrição mesmo assim.)") }
            for x in issues {
                let g = IssueGuide.guide(x.code)
                o.append("- **\(g.title)** (`\(x.code)`, \(x.severity == "bad" ? "problema" : "atenção")): \(g.impact) Como corrigir: \(g.fix)\(x.detail.isEmpty ? "" : " Detalhe: \(x.detail)")")
            }
        case .delete:
            o.append("# Avaliar se é seguro apagar a skill `\(item.name)`")
            o.append("""
            NÃO apague nada por conta própria. Avalie e responda:
            1. Outras skills, configs, scripts ou projetos dependem desta skill (citam o nome ou os arquivos dela)?
            2. Há skill duplicada ou equivalente que cubra o mesmo uso?
            3. Quais ferramentas a usam hoje (lista abaixo) e o que muda para cada uma se ela sumir.
            4. Veredito (seguro / arriscado / não apagar) e os passos EXATOS e seguros para apagar, na ordem, incluindo como desfazer.
               Se ela veio do CLI `skills`, o caminho é `skills remove -g <nome>` (tira da pasta global e do lock); atalhos que sobrarem nas ferramentas devem ser removidos depois.
            Eu executo os passos; você só recomenda.
            """)
        }
        o.append("## Dados da skill")
        o.append("- Nome: `\(item.name)`\(item.dir.isEmpty || item.dir == item.name ? "" : " (pasta `\(item.dir)`)")")
        o.append("- Caminho(s): " + item.keys.map { "`\($0)`" }.joined(separator: ", "))
        o.append("- Origem: \(item.provenanceLabel)")
        o.append("- Ferramentas que a veem: \(item.harnesses.isEmpty ? "nenhuma" : item.harnesses.joined(separator: ", "))")
        if let r = item.restrictedTo { o.append("- Restrita a: \(r.joined(separator: ", "))") }
        if kind != .fix {
            o.append("- Problemas registrados pelo app: " + (issues.isEmpty ? "nenhum" : issues.map { IssueGuide.guide($0.code).title }.joined(separator: "; ")))
        }
        o.append("## SKILL.md atual")
        if let s = skillMD {
            let cut = s.utf8.count > maxText
            let text = cut ? String(decoding: Data(s.utf8.prefix(maxText)), as: UTF8.self) : s
            // cerca maior que qualquer sequencia de crases do texto: o conteudo nunca fecha o bloco antes da hora
            let run = text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
            let fence = String(repeating: "`", count: max(3, run + 1))
            o.append("\(fence)markdown\n\(text)\n\(fence)")
            if cut { o.append("(Texto cortado em \(maxText / 1024) KB de \(s.utf8.count / 1024) KB.)") }
        } else {
            o.append("(O app não conseguiu ler o SKILL.md.)")
        }
        return o.joined(separator: "\n\n") + "\n"
    }
}
