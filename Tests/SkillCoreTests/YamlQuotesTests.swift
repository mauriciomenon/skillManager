import Foundation
import Testing
@testable import SkillCore

/// O CLI `skills` pula a skill com YAML invalido; o app nao pode acusar falso positivo em YAML valido (aspas escapadas, comentario).
@Test func quotedYamlScalarsAreParsedLikeYamlDoes() {
    func fm(_ line: String) -> (value: String?, problems: [String]) {
        let r = Frontmatter.parse("---\nname: x\ndescription: \(line)\n---\ncorpo\n")
        return (r.fields["description"], r.problems)
    }
    #expect(fm(#""texto" # nota"#) == ("texto", []))
    #expect(fm(#""a \"b\" c""#) == (#"a "b" c"#, []))                       // aspas duplas escapadas
    #expect(fm("'it''s ok'") == ("it's ok", []))                            // aspas simples dobradas
    #expect(fm(#""com: dois pontos""#) == ("com: dois pontos", []))         // ": " so e problema SEM aspas
    #expect(fm(#""aberta"#).problems.isEmpty == false)                      // aspas nao fechadas
    #expect(fm("sem aspas: erro").problems.isEmpty == false)                // ": " em escalar simples
    #expect(fm(#""ABC""#) == ("ABC", []))                              // \uXXXX decodifica (nao vira texto literal)
    #expect(fm(#""x\x41y\ tz""#) == ("xAy tz", []))                         // \xNN e "\ " (espaco escapado)
    #expect(fm(#""ruim \q""#).problems.isEmpty == false)                    // escape que o YAML nao define
    #expect(fm(#""ruim \u12""#).problems.isEmpty == false)                  // \u incompleto
    #expect(fm(#""abc" xyz"#).problems.isEmpty == false)                    // texto solto depois de fechar as aspas
    #expect(fm(##""abc"# x"##).problems.isEmpty == false)                   // `#` colado nas aspas nao e comentario
}
