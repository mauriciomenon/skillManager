import Foundation
import Testing
@testable import SkillCore

@Test func statSeriesKeepsLastScanOfEachDayInOrder() async throws {
    let db = try Database(path: ":memory:")
    for (ts, total) in [("2026-10-12T23-00-00Z", 12), ("2026-10-11T10-00-00Z", 5), ("2026-10-12T08-00-00Z", 9)] {
        try await db.exec("INSERT INTO stat_snapshot VALUES(?,?,?,?,?)", [.text(ts), .int(Int64(total)), .int(1), .int(2), .int(300)])
    }
    let s = try await db.statSeries()
    #expect(s.map(\.day) == ["2026-10-11", "2026-10-12"])
    #expect(s.map(\.total) == [5, 12])                       // o ultimo scan do dia 12 (23h), nao o das 8h
    #expect(s[1].date > s[0].date)
}
