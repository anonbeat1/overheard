import AVFoundation
import XCTest
@testable import Overheard

final class MicMuteTests: XCTestCase {
    func testSilenceZeroesSamplesAndKeepsLength() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160)!
        buffer.frameLength = 160
        for i in 0..<160 { buffer.floatChannelData![0][i] = 0.5 }
        MicCapture.silence(buffer)
        XCTAssertEqual(buffer.frameLength, 160)
        XCTAssertTrue((0..<160).allSatisfy { buffer.floatChannelData![0][$0] == 0 })
    }

    func testEchoIsStillRemovedWhenMutedMostOfTheCall() {
        let sys = [Float](repeating: 0.5, count: 16000 * 10)
        var mic = sys.map { $0 * 0.2 } // eco dagli altoparlanti
        for i in 0..<(16000 * 7) { mic[i] = 0 } // 70% in muto
        let out = EchoGate.clean(mic: mic, sys: sys).out
        XCTAssertTrue(out.allSatisfy { $0 == 0 })
    }
}

final class CallMuteTests: XCTestCase {
    func testButtonLabelSaysWhetherYouAreMuted() {
        XCTAssertEqual(CallMute.state(labels: ["Unmute"], source: "webex"), true)
        XCTAssertEqual(CallMute.state(labels: ["Mute, button"], source: "webex"), false)
        XCTAssertEqual(CallMute.state(labels: ["Attiva microfono (⌘ + d)"], source: "meet"), true)
        XCTAssertEqual(CallMute.state(labels: ["Turn off microphone"], source: "meet"), false)
    }

    func testDoubtfulLabelsNeverMute() {
        XCTAssertNil(CallMute.state(labels: ["Unmute (m)"], source: "meet")) // volume di un video
        XCTAssertNil(CallMute.state(labels: ["Mute", "Unmute"], source: "webex"))
        XCTAssertNil(CallMute.state(labels: ["Mute or unmute yourself", "Mute all participants"], source: "webex"))
    }

    func testGenericUnmuteInAChatAppIsNotTheMicrophone() {
        XCTAssertNil(CallMute.state(labels: ["Unmute"], source: "whatsapp"))
        XCTAssertNil(CallMute.state(labels: ["Riattiva audio"], source: "telegram"))
    }

    func testInvisibleMarksInLabelsAreIgnored() {
        XCTAssertEqual(CallMute.state(labels: ["\u{200E}Mute Microphone"], source: "whatsapp"), false)
    }
}
