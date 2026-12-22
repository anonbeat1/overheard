import XCTest
@testable import Overheard

/// Regole di contenuto del riassunto: filtro chiacchiere e istruzioni dell'utente.
final class SummaryFocusTests: XCTestCase {
    func testNothingAddedWhenOffAndEmpty() {
        XCTAssertEqual(Summarizer.focusRules(skipChitChat: false, custom: "  \n", marks: ["01:00"]), "")
    }

    func testFilterKeepsBookmarkedMoments() {
        let rules = Summarizer.focusRules(skipChitChat: true, custom: "", marks: ["01:00", "02:30"])
        XCTAssertTrue(rules.contains("small talk"))
        XCTAssertTrue(rules.contains("01:00, 02:30"))
        XCTAssertFalse(rules.contains("preferences"))
    }

    func testCustomInstructionsAreCappedAndIndependentOfFilter() {
        let rules = Summarizer.focusRules(skipChitChat: false, custom: String(repeating: "x", count: Summarizer.customLimit + 100), marks: [])
        XCTAssertFalse(rules.contains("small talk"))
        XCTAssertEqual(rules.filter { $0 == "x" }.count, Summarizer.customLimit)
    }
}
