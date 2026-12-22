import XCTest
@testable import Overheard

final class SessionSummaryTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        c.firstWeekday = 2 // lunedì
        return c
    }()

    private func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    func testTotalsSplitTodayAndWeek() {
        // mercoledì 16 dicembre 2026
        let now = date("2026-12-16 15:00")
        let t = SessionSummary.totals([
            (date("2026-12-16 09:04"), 3600), // oggi
            (date("2026-12-16 11:30"), 1800), // oggi
            (date("2026-12-14 10:00"), 600),  // lunedì, stessa settimana
            (date("2026-12-13 23:59"), 7200), // domenica scorsa: fuori
        ], now: now, calendar: calendar)
        XCTAssertEqual(t.today, .init(count: 2, seconds: 5400))
        XCTAssertEqual(t.week, .init(count: 3, seconds: 6000))
    }

    func testSessionWithoutKnownDurationCountsButAddsNoHours() {
        let now = date("2026-12-16 15:00")
        let t = SessionSummary.totals([(date("2026-12-16 09:00"), nil), (date("2026-12-16 10:00"), 60)], now: now, calendar: calendar)
        XCTAssertEqual(t.today, .init(count: 2, seconds: 60))
    }

    func testFutureSessionsAreIgnored() {
        let now = date("2026-12-16 15:00")
        let t = SessionSummary.totals([(date("2026-12-16 18:00"), 60)], now: now, calendar: calendar)
        XCTAssertEqual(t.today, .init())
        XCTAssertEqual(t.week, .init())
    }

    func testSetDoneTogglesOnlyTheCheckboxAndRejectsOtherLines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("summary.md")
        try "## Cose da fare\n- [ ] Mandare il preventivo\n- [ ] Fissare la call\n".write(to: url, atomically: true, encoding: .utf8)

        XCTAssertEqual(try SummaryLine.setDone(in: dir, line: 1, done: true), "- [x] Mandare il preventivo")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "## Cose da fare\n- [x] Mandare il preventivo\n- [ ] Fissare la call\n")
        XCTAssertEqual(try SummaryLine.setDone(in: dir, line: 1, done: false), "- [ ] Mandare il preventivo")
        XCTAssertThrowsError(try SummaryLine.setDone(in: dir, line: 0, done: true)) // intestazione, non una cosa da fare
        XCTAssertThrowsError(try SummaryLine.setDone(in: dir, line: 99, done: true))
    }

    func testLayoutDecodeKeepsOrderHidesAndAppendsNewSections() {
        let e = WidgetLayout.decode(order: "actions,bogus,stats,actions", hidden: "stats")
        XCTAssertEqual(e.map(\.section), [.actions, .stats, .recent]) // doppioni e voci ignote scartati, la nuova in coda
        XCTAssertEqual(e.map(\.enabled), [true, false, true])
        XCTAssertEqual(WidgetLayout.decode(order: "", hidden: "").map(\.section), WidgetLayout.Section.allCases)
    }
}
