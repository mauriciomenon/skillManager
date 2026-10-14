import Foundation

/// Diff de linhas ("- sai" / "+ entra") com o algoritmo da biblioteca padrao (`CollectionDifference`). Usado na restauracao de
/// config e na comparacao de copias de uma skill. `max` corta a lista (o total continua certo em `removed`/`added`).
public enum TextDiff {
    public struct Result: Equatable, Sendable { public let lines: [String]; public let removed: Int; public let added: Int }

    public static func lines(from old: String, to new: String, max: Int = 400) -> Result {
        var out: [String] = [], removed = 0, added = 0
        for c in new.components(separatedBy: "\n").difference(from: old.components(separatedBy: "\n")) {
            switch c {
            case .remove(_, let l, _): removed += 1; if out.count < max { out.append("- " + l) }
            case .insert(_, let l, _): added += 1; if out.count < max { out.append("+ " + l) }
            }
        }
        return Result(lines: out, removed: removed, added: added)
    }
}
