import Foundation

public enum Search {
    public enum Mode: Sendable { case regex, fuzzy(tolerance: Double) } // tolerance 0...1 (0 = exato, 1 = frouxo)

    /// Filtra e ordena por relevancia. Regex invalida retorna vazio (a UI mostra o erro via `validate`).
    public static func run(_ items: [String], query q: String, mode: Mode) -> [String] {
        guard !q.isEmpty else { return items }
        switch mode {
        case .regex:
            guard let re = try? NSRegularExpression(pattern: q, options: [.caseInsensitive]) else { return [] }
            return items.filter { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        case .fuzzy(let tol):
            let min = 1.0 - tol
            return items.compactMap { s in fuzzyScore(q, s).flatMap { $0 >= min ? ($0, s) : nil } }
                .sorted { $0.0 > $1.0 }.map(\.1)
        }
    }

    public static func validate(regex: String) -> Bool { (try? NSRegularExpression(pattern: regex)) != nil }

    /// Subsequencia (como fzf) com bonus por consecutivos e inicio de palavra; normalizado em 0...1.
    /// nil = nao casa. ponytail: O(n*m) guloso, nao otimo; trocar por Smith-Waterman se o ranking incomodar.
    static func fuzzyScore(_ q: String, _ s: String) -> Double? {
        let q = Array(q.lowercased()), s = Array(s.lowercased())
        var qi = 0, score = 0.0, streak = 0.0
        for (i, c) in s.enumerated() where qi < q.count && c == q[qi] {
            streak = (i > 0 && qi > 0 && s[i - 1] == q[qi - 1]) ? streak + 1 : 0
            let boundary = (i == 0 || "-_ /".contains(s[i - 1])) ? 1.5 : 0
            score += 1 + streak + boundary
            qi += 1
        }
        guard qi == q.count else { return nil }
        let best = Double(q.count) * 2.5 + Double(q.count)  // teto aproximado
        return min(1, score / best)
    }
}
