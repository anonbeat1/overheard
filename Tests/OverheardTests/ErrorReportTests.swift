import XCTest
@testable import Overheard

final class ErrorReportTests: XCTestCase {
    private func report(_ message: String = "boom", folder: String? = "2026-12-11_100221") -> ErrorReport {
        var r = ErrorReports.make(kind: "transcription", message: message, detail: "stderr", context: ["engine": "local"], folder: folder)
        r.sent = Date()
        return r
    }

    func testRedactRemovesHomeFolderMeetingNamesAndEmails() {
        let raw = "\(NSHomeDirectory())/Meetings/2026-12-11_100221/mic.wav mario.rossi@example.com failed"
        let out = ErrorReports.redact(raw)
        XCTAssertFalse(out.contains(NSHomeDirectory()))
        XCTAssertFalse(out.contains("2026-12-11_100221"))
        XCTAssertFalse(out.contains("mario.rossi@example.com"))
        XCTAssertTrue(out.contains("~/Meetings/<meeting>/mic.wav"))
    }

    func testRedactKeepsTheTailOfLongText() {
        let out = ErrorReports.redact(String(repeating: "a", count: 10_000) + "FINE", limit: 100)
        XCTAssertEqual(out.count, 101)
        XCTAssertTrue(out.hasSuffix("FINE"))
    }

    func testSignatureIgnoresVariableParts() {
        let a = ErrorReports.signature(kind: "t", message: "failed at /Users/a/Meetings/x 123", app: "1.0")
        let b = ErrorReports.signature(kind: "t", message: "failed at /Users/b/Other/y 999", app: "1.0")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, ErrorReports.signature(kind: "t", message: "different problem", app: "1.0"))
        XCTAssertNotEqual(a, ErrorReports.signature(kind: "t", message: "failed at /Users/a/Meetings/x 123", app: "1.1"))
    }

    func testOutgoingCopyAndTextNeverCarryTheMeetingFolder() throws {
        let r = report()
        XCTAssertNil(r.outgoing.folder)
        XCTAssertNil(r.outgoing.sent)
        XCTAssertFalse(ErrorReports.text(r).contains("2026-12-11_100221"))
        let json = String(decoding: try JSONEncoder().encode(r.outgoing), as: UTF8.self)
        XCTAssertFalse(json.contains("2026-12-11_100221"))
    }

    func testIssueURLStaysShortAndPrefilled() throws {
        var r = report()
        r.detail = String(repeating: "x", count: 50_000)
        let url = try XCTUnwrap(ErrorReports.issueURL(r))
        XCTAssertLessThan(url.absoluteString.count, 9000)
        XCTAssertTrue(url.absoluteString.hasPrefix("https://github.com/\(ErrorReports.repository)/issues/new?"))
        XCTAssertTrue(url.absoluteString.contains("title="))
    }

    func testAutoSendIsThrottledPerSignatureAndPerDay() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "reports-test-\(UUID().uuidString)"))
        let now = Date()
        let r = report("same")
        XCTAssertTrue(ErrorReports.mayAutoSend(r, defaults: defaults, now: now))
        ErrorReports.markSent(r, defaults: defaults, now: now)
        XCTAssertFalse(ErrorReports.mayAutoSend(r, defaults: defaults, now: now.addingTimeInterval(3600)))
        XCTAssertTrue(ErrorReports.mayAutoSend(r, defaults: defaults, now: now.addingTimeInterval(25 * 3600)))
        for i in 0..<ErrorReports.dailyLimit { ErrorReports.markSent(report("e\(i) distinct \(String(repeating: "z", count: i))"), defaults: defaults, now: now) }
        XCTAssertFalse(ErrorReports.mayAutoSend(report("brand new error"), defaults: defaults, now: now.addingTimeInterval(60)))
    }

    func testToolFailureKeepsFullStderrForTheReport() {
        let e = TranscriptionError.tool(message: "m", stderr: "line1\nE5RT failed")
        XCTAssertEqual(e.localizedDescription, "m")
        XCTAssertTrue(ErrorReports.detail(of: e).contains("E5RT failed"))
        XCTAssertNotEqual(Transcriber.friendlyToolError("Failed to allocate E5 buffer object. E5RT: Failed"), "Failed to allocate E5 buffer object. E5RT: Failed")
    }
}
