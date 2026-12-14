import XCTest
@testable import Overheard

final class RecordingSilenceTests: XCTestCase {
    func testStopsFiveMinutesAfterWarning() {
        var silence = RecordingSilence()
        XCTAssertNil(silence.poll(now: 119, lastSound: 0))
        guard case .warn = silence.poll(now: 120, lastSound: 0) else { return XCTFail("Expected a warning") }
        XCTAssertNil(silence.poll(now: 419, lastSound: 0))
        XCTAssertEqual(silence.poll(now: 420, lastSound: 0), .stop)
    }

    func testResumedAudioCancelsStop() {
        var silence = RecordingSilence()
        guard case let .warn(id) = silence.poll(now: 120, lastSound: 0) else { return XCTFail("Expected a warning") }
        XCTAssertEqual(silence.poll(now: 420, lastSound: 419), .dismiss(id))
        XCTAssertNil(silence.warningID)
        XCTAssertNil(silence.poll(now: 421, lastSound: 419))
    }

    func testKeepRecordingSkipsThisSilentPeriod() {
        var silence = RecordingSilence()
        guard case let .warn(id) = silence.poll(now: 120, lastSound: 0) else { return XCTFail("Expected a warning") }
        silence.keepRecording(now: 121)
        XCTAssertNil(silence.poll(now: 800, lastSound: 0))
        XCTAssertNil(silence.poll(now: 900, lastSound: 899))
        guard case let .warn(nextID) = silence.poll(now: 1019, lastSound: 899) else { return XCTFail("Expected a new warning") }
        XCTAssertNotEqual(id, nextID)
    }
}
