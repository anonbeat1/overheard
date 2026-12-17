import XCTest
@testable import Overheard

final class CalendarMatchTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }
    private func event(_ id: String, _ start: Double, _ end: Double) -> CalendarCandidate {
        CalendarCandidate(id: id, title: id, start: at(start), end: at(end))
    }

    func testCallInsideItsEventIsAClearMatch() {
        let s = CalendarMatch.best(callStart: at(1), callEnd: at(58), candidates: [event("standup", 0, 60), event("altro giorno", 600, 660)])
        XCTAssertEqual(s?.candidate.id, "standup")
        XCTAssertEqual(s?.confidence, .high)
    }

    func testShortCallInsideLongEventStillCountsAsFullyCovered() {
        let s = CalendarMatch.best(callStart: at(0), callEnd: at(20), candidates: [event("workshop", 0, 120)])
        XCTAssertEqual(s?.candidate.id, "workshop")
        XCTAssertEqual(s?.confidence, .high)
    }

    func testBackToBackMeetingsPickTheOneThatStartsNearest() {
        let s = CalendarMatch.best(callStart: at(31), callEnd: at(58), candidates: [event("prima", 0, 30), event("dopo", 30, 60)])
        XCTAssertEqual(s?.candidate.id, "dopo")
    }

    func testOverlappingEventsAreOnlyALowConfidenceSuggestion() {
        let s = CalendarMatch.best(callStart: at(0), callEnd: at(60), candidates: [event("a", 0, 60), event("b", 5, 60)])
        XCTAssertEqual(s?.confidence, .low) // due candidati quasi uguali: non si sceglie da soli
    }

    func testNoOverlapMeansNoSuggestion() {
        XCTAssertNil(CalendarMatch.best(callStart: at(0), callEnd: at(30), candidates: [event("dopo", 90, 120)]))
        XCTAssertNil(CalendarMatch.best(callStart: at(0), callEnd: nil, candidates: [event("dopo", 90, 120)]))
    }

    func testUnknownEndUsesOnlyTheStart() {
        XCTAssertEqual(CalendarMatch.best(callStart: at(-5), callEnd: nil, candidates: [event("call", 0, 60)])?.candidate.id, "call")
        XCTAssertNil(CalendarMatch.best(callStart: at(-30), callEnd: nil, candidates: [event("call", 0, 60)]))
    }

    func testLateStartLowersConfidence() {
        let s = CalendarMatch.best(callStart: at(30), callEnd: at(60), candidates: [event("call", 0, 60)])
        XCTAssertEqual(s?.confidence, .low) // iniziata a metà evento
    }
}
