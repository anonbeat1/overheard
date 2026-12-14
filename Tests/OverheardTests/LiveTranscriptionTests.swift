import XCTest
@testable import Overheard

final class LiveTranscriptionTests: XCTestCase {
    @MainActor
    func testProgressStaysWithItsMeetingAndAttempt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first", isDirectory: true)
        let second = root.appendingPathComponent("second", isDirectory: true)
        for dir in [first, second] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        }
        let firstMarker = first.appendingPathComponent(".transcribing")
        let secondMarker = second.appendingPathComponent(".transcribing")
        let live = LiveTranscriptions()
        let id = try XCTUnwrap(live.begin(first.path, marker: firstMarker))
        let otherID = try XCTUnwrap(live.begin(second.path, marker: secondMarker))
        XCTAssertNil(live.begin(first.path, marker: firstMarker))

        live.update(first.path, id: id, phase: .uploading)
        live.update(first.path, id: id, phase: .uploading, percent: 42, fromUpload: true)
        live.update(first.path, id: id, phase: .uploading, percent: 12, fromUpload: true)
        XCTAssertEqual(live.attempts[first.path]?.percent, 42)
        XCTAssertEqual(live.attempts[second.path]?.phase, .preparing)
        XCTAssertNil(live.attempts[second.path]?.percent)

        live.update(first.path, id: id, phase: .processing, fromUpload: true)
        XCTAssertEqual(live.attempts[first.path]?.phase, .processing)
        XCTAssertNil(live.attempts[first.path]?.percent)
        live.update(first.path, id: id, phase: .preparing)
        live.update(first.path, id: id, phase: .processing, fromUpload: true)
        XCTAssertEqual(live.attempts[first.path]?.phase, .preparing)
        live.update(first.path, id: id, phase: .transcribing, percent: 100)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstMarker.path))
        live.update(first.path, id: id, phase: .saving)
        XCTAssertNil(live.attempts[first.path]?.percent)
        live.finish(first.path, id: id, marker: firstMarker)
        XCTAssertNil(live.attempts[first.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstMarker.path))

        let retry = try XCTUnwrap(live.begin(first.path, marker: firstMarker))
        live.update(first.path, id: id, phase: .saving)
        live.finish(first.path, id: id, marker: firstMarker)
        XCTAssertEqual(live.attempts[first.path]?.id, retry)
        XCTAssertEqual(live.attempts[first.path]?.phase, .preparing)
        XCTAssertEqual(live.attempts[second.path]?.id, otherID)
    }
}
