import XCTest
@testable import Overheard

final class TranscriptChunkingTests: XCTestCase {
    func testChunkRangesCoverTheWholeRecording() {
        let r = Transcriber.chunkRanges(total: 4.7 * 3600, length: 1800)
        XCTAssertEqual(r.first?.start, 0)
        XCTAssertEqual(r.reduce(0) { $0 + $1.length }, 4.7 * 3600, accuracy: 0.001)
        for (a, b) in zip(r, r.dropFirst()) { XCTAssertEqual(a.start + a.length, b.start, accuracy: 0.001) }
        XCTAssertTrue(r.allSatisfy { $0.length <= 1800 * 1.25 })
    }

    func testShortRemainderMergesIntoLastChunk() {
        let r = Transcriber.chunkRanges(total: 1800 * 2 + 60, length: 1800)
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r.last?.length, 1860)
    }

    func testShiftStampsMovesOnlyTurnLines() {
        let md = "**[00:05] Parlante 1:** ciao 12:30\n\n**[10:00] Antonio:** ok"
        XCTAssertEqual(Transcriber.shiftStamps(md, by: 3600), "**[1:00:05] Parlante 1:** ciao 12:30\n\n**[1:10:00] Antonio:** ok")
        XCTAssertEqual(Transcriber.shiftStamps(md, by: 0), md)
    }

    func testCrashMessageIsExplained() {
        let raw = "libc++abi: terminating due to uncaught exception of type std::overflow_error"
        XCTAssertNotEqual(Transcriber.friendlyToolError(raw), raw)
        XCTAssertEqual(Transcriber.friendlyToolError("chiave non valida"), "chiave non valida")
    }
}

final class SpeechSegmentsTests: XCTestCase {
    private func tone(_ seconds: Double) -> [Float] { (0..<Int(seconds * 16000)).map { Float(sin(Double($0) * 0.1)) * 0.3 } }
    private func quiet(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * 16000)) }

    func testSilentRecordingHasNoSegments() {
        XCTAssertTrue(Transcriber.speechSegments(sys: quiet(600), mic: quiet(600)).isEmpty)
    }

    func testLongSilenceIsCutAndShortPauseIsKept() {
        // 10 s di voce, 30 s di pausa (resta), 10 s di voce, 120 s di silenzio (taglio), 10 s di voce
        let sys = tone(10) + quiet(30) + tone(10) + quiet(120) + tone(10)
        let s = Transcriber.speechSegments(sys: sys, mic: [])
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].start, 0, accuracy: 0.2)
        XCTAssertEqual(s[0].end, 51, accuracy: 0.3)
        XCTAssertEqual(s[1].start, 169, accuracy: 0.3)
        XCTAssertEqual(s[1].end, 180, accuracy: 0.3)
    }

    func testMicAloneCountsAsSpeech() {
        XCTAssertEqual(Transcriber.speechSegments(sys: quiet(20), mic: tone(5) + quiet(15)).count, 1)
    }
}

final class SilentGapsTests: XCTestCase {
    func testReportsLongGapsAndTail() {
        let md = "**[00:10] A:** uno due tre\n\n**[10:00] A:** quattro\n\n**[10:30] B:** cinque"
        let gaps = Transcriber.silentGaps(TranscriptLine.parse(md), total: 3600)
        XCTAssertEqual(gaps.count, 2)
        XCTAssertEqual(gaps[0].start, 11.2, accuracy: 0.1)
        XCTAssertEqual(gaps[0].end, 600, accuracy: 0.1)
        XCTAssertEqual(gaps[1].end, 3600, accuracy: 0.1)
    }

    func testShortPausesAreNotReported() {
        let md = "**[00:05] A:** ciao\n\n**[01:00] B:** salve"
        XCTAssertTrue(Transcriber.silentGaps(TranscriptLine.parse(md), total: 100).isEmpty)
    }

    func testAssembledHeaderStaysOneBlockForTheParser() {
        let md = "**[00:05] A:** ciao\n\n**[30:00] B:** salve\n"
        let out = Transcriber.assemble(md, total: 3 * 3600, notes: ["_nota_"])
        XCTAssertTrue(out.contains("00:05") && out.contains("3:00:00"))
        XCTAssertEqual(TranscriptLine.parse(out).filter { !$0.speaker.isEmpty }.count, 2)
        XCTAssertEqual(TranscriptLine.parse(out).filter { $0.speaker.isEmpty }.count, 0)
    }
}

final class LoudnessTests: XCTestCase {
    func testLevelsTrackLoudAndSilentHalves() throws {
        let tone = (0..<(16000 * 10)).map { Float(sin(Double($0) * 0.3)) * 0.5 }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loud-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try Transcriber.writeWav(tone + [Float](repeating: 0, count: 16000 * 10), to: url)
        let l = try XCTUnwrap(Loudness.levels(of: url, buckets: 20))
        XCTAssertEqual(l.count, 20)
        XCTAssertEqual(l[2], -9, accuracy: 1.5)            // 0,5 di ampiezza = circa -9 dBFS RMS
        XCTAssertEqual(l[17], Loudness.floorDB, accuracy: 0.1)
    }

    func testProfileTakesTheLouderTrack() {
        XCTAssertEqual(zip([-60, -10], [-20, -30]).map(max), [-20, -10])
        XCTAssertEqual(Loudness.db(meanSquare: 0), Loudness.floorDB)
    }
}
