import Foundation

/// Um ponto do grafico de evolucao: o ULTIMO scan de cada dia (varios scans no mesmo dia viram um ponto).
public struct StatPoint: Identifiable, Equatable, Sendable {
    public var id: String { day }
    public let day: String          // "2026-10-12"
    public let total: Int, broken: Int, bad: Int, tokens: Int
    public var date: Date { (try? Date(day + "T12:00:00Z", strategy: .iso8601)) ?? .distantPast }   // meio-dia UTC: o ponto cai no dia certo
}


public extension Database {
    /// Serie diaria em ordem cronologica. `ts` gravado por `isoStamp()` ("2026-10-12T22-11-03Z"): o dia sao os 10 primeiros caracteres.
    func statSeries(days: Int = 180) throws -> [StatPoint] {
        var lastOfDay: [String: StatPoint] = [:]
        for r in try query("SELECT ts, total, broken, bad, ctx_tokens FROM stat_snapshot ORDER BY ts") {
            guard let ts = r["ts"]?.string, ts.count >= 10 else { continue }
            let day = String(ts.prefix(10))
            lastOfDay[day] = StatPoint(day: day, total: Int(r["total"]?.int ?? 0), broken: Int(r["broken"]?.int ?? 0),
                                       bad: Int(r["bad"]?.int ?? 0), tokens: Int(r["ctx_tokens"]?.int ?? 0))
        }
        return Array(lastOfDay.values.sorted { $0.day < $1.day }.suffix(days))
    }
}
