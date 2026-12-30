import AVFoundation
import XCTest
@testable import Overheard

final class MicFormatTests: XCTestCase {
    /// Campioni interleaved a 16 bit: il canale c vale sempre (c + 1) * 100.
    private func sample(channels: Int, frames: Int = 480, planar: Bool = false) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(2 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(2 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 16, mReserved: 0)
        let data = (0..<frames).flatMap { _ in (0..<channels).map { Int16(($0 + 1) * 100) } }
        let bytes = data.count * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                           customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
        _ = data.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes) }
        var desc: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &desc)
        var out: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: desc!,
            sampleCount: frames, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &out)
        return try XCTUnwrap(out)
    }

    func testManyChannelsKeepTheFirstOne() throws {
        for channels in [3, 9] {
            let buf = try XCTUnwrap(MicCapture.pcmBuffer(from: sample(channels: channels)))
            XCTAssertEqual(buf.format.channelCount, 1)
            XCTAssertEqual(buf.frameLength, 480)
            let values = UnsafeBufferPointer(start: buf.int16ChannelData![0], count: Int(buf.frameLength))
            XCTAssertTrue(values.allSatisfy { $0 == 100 }, "\(channels) canali")
        }
    }

    func testMonoAndStereoAreUnchanged() throws {
        for channels in [1, 2] {
            let buf = try XCTUnwrap(MicCapture.pcmBuffer(from: sample(channels: channels)))
            XCTAssertEqual(Int(buf.format.channelCount), channels)
        }
    }

    func testChannelCountChangingMidRecordingKeepsWriting() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mic-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try PaddedWriter(url: url, label: "test", sampleRate: 16000, channels: 1, activity: CaptureActivity(), log: { _ in })
        for channels in [1, 3, 9, 1] {
            for _ in 0..<25 { writer.write(try XCTUnwrap(MicCapture.pcmBuffer(from: sample(channels: channels)))) }
        }
        writer.close()
        XCTAssertEqual(Double(try AVAudioFile(forReading: url).length) / 16000, 1, accuracy: 0.05)
    }

    /// Float 32 a canali separati: il canale c vale sempre (c + 1) / 10.
    func testPlanarFloatKeepsTheFirstChannel() throws {
        for channels in [3, 9] {
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, interleaved: false,
                channelLayout: try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels))))
            let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
            source.frameLength = 480
            for c in 0..<channels { for i in 0..<480 { source.floatChannelData![c][i] = Float(c + 1) / 10 } }
            var desc: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: format.streamDescription, layoutSize: 0, layout: nil,
                                           magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &desc)
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateWithPacketDescriptions(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                refcon: nil, formatDescription: try XCTUnwrap(desc), sampleCount: 480, presentationTimeStamp: .zero,
                packetDescriptions: nil, sampleBufferOut: &sample)
            XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(try XCTUnwrap(sample), blockBufferAllocator: nil,
                blockBufferMemoryAllocator: nil, flags: 0, bufferList: source.audioBufferList), noErr)
            let buf = try XCTUnwrap(MicCapture.pcmBuffer(from: try XCTUnwrap(sample)))
            XCTAssertEqual(buf.format.channelCount, 1)
            XCTAssertTrue(UnsafeBufferPointer(start: buf.floatChannelData![0], count: 480).allSatisfy { $0 == 0.1 }, "\(channels) canali")
        }
    }
}
