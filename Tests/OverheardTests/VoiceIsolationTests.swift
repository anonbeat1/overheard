import AVFoundation
import XCTest
@testable import Overheard

final class VoiceIsolationTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("iso-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func wav(_ name: String, frames: Int, noise: Float) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Transcriber.writeWav((0..<frames).map { _ in noise == 0 ? 0 : Float.random(in: -noise...noise) }, to: url)
        return url
    }

    private func length(_ name: String) throws -> Int { Int(try AVAudioFile(forReading: dir.appendingPathComponent(name)).length) }

    func testKeepsTheSameNumberOfSamples() throws {
        let src = try wav("a.wav", frames: 50_001, noise: 0.1)
        try VoiceIsolation.process(src, to: dir.appendingPathComponent("b.wav"))
        XCTAssertEqual(try length("b.wav"), 50_001)
    }

    func testCloseFiltersTheMicAndLeavesNoTemporaryFiles() throws {
        _ = try wav("mic.tmp.wav", frames: 32_000, noise: 0.1)
        _ = try wav("recording.tmp.wav", frames: 32_000, noise: 0)
        XCTAssertTrue(Recovery.close(dir, isolateVoice: true))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".wav") }.sorted(),
                       ["mic.wav", "recording.wav"])
        XCTAssertEqual(try length("mic.wav"), 32_000)
    }

    func testAnUnreadableMicIsNeverLost() throws {
        try Data("rotto".utf8).write(to: dir.appendingPathComponent("mic.tmp.wav"))
        _ = try wav("recording.tmp.wav", frames: 16_000, noise: 0)
        XCTAssertTrue(Recovery.close(dir, isolateVoice: true))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("mic.wav")), Data("rotto".utf8))
    }
}
