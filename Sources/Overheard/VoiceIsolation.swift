// Toglie tastiera e rumori di fondo dal microfono, a registrazione finita, con l'isolamento vocale di Apple.
// Gira sul Mac in modalità offline: non tocca i dispositivi audio, quindi non disturba la call.
import AVFoundation

enum VoiceIsolation {
    /// Scrive in `dst` la voce di `src`, con lo stesso formato e lo stesso numero di campioni (allineata alla call).
    static func process(_ src: URL, to dst: URL) throws {
        let input = try AVAudioFile(forReading: src)
        let format = input.processingFormat
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        let effect = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        engine.attach(player)
        engine.attach(effect)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        engine.connect(player, to: effect, format: format)
        engine.connect(effect, to: engine.mainMixerNode, format: format)
        var model = kAUSoundIsolationSoundType_Voice
        if #available(macOS 15, *) { model = kAUSoundIsolationSoundType_HighQualityVoice }
        let status = AudioUnitSetParameter(effect.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate),
                                           kAudioUnitScope_Global, 0, AudioUnitParameterValue(model), 0)
        guard status == noErr else { throw CaptureError.status("Isolamento vocale", status) }
        try engine.start()
        defer { engine.stop() }
        player.scheduleFile(input, at: nil)
        player.play()

        // si chiude quando esce dallo scope: l'intestazione WAV è completa solo dopo
        let output = try AVAudioFile(forWriting: dst, settings: input.fileFormat.settings,
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096) else {
            throw CaptureError.status("Isolamento vocale", -1)
        }
        // il filtro ritarda l'audio: si scartano i primi campioni per non sfasare il mic rispetto alla call
        var skip = Int((effect.auAudioUnit.latency * format.sampleRate).rounded())
        var left = input.length
        while left > 0 {
            guard try engine.renderOffline(4096, to: buffer) == .success, buffer.frameLength > 0,
                  let samples = buffer.floatChannelData?[0] else { throw CaptureError.status("Isolamento vocale", -1) }
            let drop = min(skip, Int(buffer.frameLength))
            skip -= drop
            let count = min(AVAudioFramePosition(Int(buffer.frameLength) - drop), left)
            guard count > 0 else { continue }
            if drop > 0 { memmove(samples, samples + drop, Int(count) * MemoryLayout<Float>.size) }
            guard (0..<Int(count)).allSatisfy({ samples[$0].isFinite }) else { throw CaptureError.status("Isolamento vocale", -1) }
            buffer.frameLength = AVAudioFrameCount(count)
            try output.write(from: buffer)
            left -= count
        }
    }
}
