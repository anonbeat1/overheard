// meeting-transcriber <cartella-meeting> [--me NOME] [--speaker PAROLA] [--language auto|CODICE]
//                                       [--model 2b|nano|REPO] [--mode clean|verbatim] [--mic FILE] [--words-json FILE]
// meeting-transcriber --prepare [--model 2b|nano|REPO]
// meeting-transcriber --check   [--model 2b|nano|REPO]
//
// Transcript locale su Apple Silicon (niente cloud) di una registrazione di Overheard:
//   recording.wav (audio della call) → diarizzazione Community-1 → "Parlante 1", "Parlante 2", …
//   mic.wav (la tua voce)            → VAD pyannote              → NOME (default "Io")
// Trascrive con Cohere Transcribe 2 (2B o Nano, MLX INT8) usando rilevamento lingua automatico o esplicito,
// modalità clean/verbatim e timestamp nativi a livello di parola per allineare parlanti e interventi.
import AudioCommon
import CohereTranscribe2
import Foundation
import SpeechVAD

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

let args = CommandLine.arguments
func option(_ name: String) -> String? {
    args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
}

let modelSpec = CohereV2Variant.resolveModelId(option("--model"))
let modelLabel = modelSpec.variant?.displayName ?? "Cohere Transcribe 2"

/// Avanzamento leggibile dall'app Overheard: le tre fasi pesano in proporzione alla dimensione dei modelli.
func progress(_ base: Double, _ weight: Double, _ label: String) -> (Double, String) -> Void {
    var last = -1
    return { frac, _ in
        let pct = Int((base + weight * min(max(frac, 0), 1)) * 100)
        if pct != last {
            last = pct
            print("PROGRESS \(pct) \(label)")
            fflush(stdout)
        }
    }
}

if args.contains("--check") {
    exit(CohereV2Model.isCached(modelSpec.modelId) ? 0 : 1)
}

if args.dropFirst().first == "--prepare" {
    let done = DispatchSemaphore(value: 0)
    var code: Int32 = 0
    Task {
        do {
            let asrWeight = modelSpec.variant?.downloadWeight ?? 0.90
            let diarWeight = (1.0 - asrWeight) * 0.72
            let vadWeight = 1.0 - asrWeight - diarWeight
            _ = try await Community1DiarizationPipeline.fromPretrained(
                progressHandler: progress(0, diarWeight, "riconoscimento voci"))
            _ = try await PyannoteVADModel.fromPretrained(
                progressHandler: progress(diarWeight, vadWeight, "rilevamento parlato"))
            let cohere = progress(diarWeight + vadWeight, asrWeight, modelLabel)
            _ = try await CohereV2Model.load(modelSpec.modelId, progressHandler: { cohere($0, "") })
            print("PROGRESS 100 pronto")
            fflush(stdout)
        } catch {
            log("errore: \(error.localizedDescription)")
            code = 1
        }
        done.signal()
    }
    done.wait()
    exit(code)
}

guard args.count >= 2, !args[1].hasPrefix("--") else {
    log("uso: meeting-transcriber <cartella-meeting> [--me NOME] [--speaker PAROLA] [--language auto|CODICE] [--model 2b|nano] [--mode clean|verbatim] [--mic FILE]")
    exit(2)
}

let dir = URL(fileURLWithPath: args[1])
let me = option("--me") ?? "Io"
let speakerWord = option("--speaker") ?? "Parlante"
let languageArg = option("--language") // nil o "auto" → rilevamento automatico (<|unklang|>)
let transcriptMode = CohereV2TranscriptMode.resolve(option("--mode"))
let wordsJSONPath = option("--words-json")
let sysURL = dir.appendingPathComponent("recording.wav")
let micURL = option("--mic").map { URL(fileURLWithPath: $0) } ?? dir.appendingPathComponent("mic.wav")

let padSeconds = 0.3
let sampleRate = 16_000

func sliceAudio(_ audio: [Float], window: SpeechWindow) -> (samples: [Float], clipStart: Double) {
    let startSample = max(0, Int((window.start - padSeconds) * Double(sampleRate)))
    let endSample = min(audio.count, Int((window.end + padSeconds) * Double(sampleRate)))
    guard startSample < endSample else { return ([], window.start) }
    return (Array(audio[startSample..<endSample]), Double(startSample) / Double(sampleRate))
}

enum TrackError: LocalizedError {
    case unreadable(String, Error)
    case empty

    var errorDescription: String? {
        switch self {
        case let .unreadable(name, error): return "\(name): \(error.localizedDescription)"
        case .empty: return "The recording contains no audio samples."
        }
    }
}

// Decodifica a piccoli blocchi: una registrazione lunga non deve superare la capacità di AVAudioPCMBuffer.
func loadTrack(_ url: URL) throws -> [Float] {
    do {
        let reader = try AudioFileChunkReader(url: url, options: .init(targetSampleRate: sampleRate))
        var samples: [Float] = []
        while let chunk = try reader.readChunk() {
            samples.append(contentsOf: chunk.samples)
        }
        return samples
    } catch {
        throw TrackError.unreadable(url.lastPathComponent, error)
    }
}

/// Segmenti fuori dalla traccia o non finiti (capita alla diarizzazione) vengono tagliati o scartati.
func clamped(_ segs: [SpeakerSegment], samples: Int) -> [SpeakerSegment] {
    let duration = Double(samples) / Double(sampleRate)
    return segs.compactMap { s in
        guard s.start.isFinite, s.end.isFinite else { return nil }
        let lower = max(0, s.start), upper = min(duration, s.end)
        return lower < upper ? SpeakerSegment(start: lower, end: upper, speaker: s.speaker) : nil
    }
}

let done = DispatchSemaphore(value: 0)
var exitCode: Int32 = 0

Task {
    do {
        let t0 = Date()
        let sys = try loadTrack(sysURL)
        let mic = FileManager.default.fileExists(atPath: micURL.path) ? try loadTrack(micURL) : []
        guard !sys.isEmpty || !mic.isEmpty else { throw TrackError.empty }
        log("audio: call \(sys.count / sampleRate)s, mic \(mic.count / sampleRate)s · modello: \(modelLabel) (\(transcriptMode.rawValue), lingua: \(languageArg ?? "auto"))")

        log("OVERHEARD_PHASE identifyingSpeakers")
        var sysSegments: [SpeakerSegment] = []
        if !sys.isEmpty {
            let diarizer = try await Community1DiarizationPipeline.fromPretrained()
            let others = try diarizer.diarize(audio: sys, sampleRate: sampleRate, speakerBounds: Community1SpeakerBounds())
            sysSegments = MeetingAssembler.smoothDiarization(clamped(others.segments.map {
                SpeakerSegment(start: Double($0.startTime), end: Double($0.endTime), speaker: "\(speakerWord) \($0.speakerId + 1)")
            }, samples: sys.count))
            log("diarizzazione: \(others.numSpeakers) parlanti, \(others.segments.count) segmenti (\(sysSegments.count) levigati)")
        }

        var micSegments: [SpeakerSegment] = []
        if !mic.isEmpty {
            let vad = try await PyannoteVADModel.fromPretrained()
            let speech = vad.detectSpeech(audio: mic, sampleRate: sampleRate)
            micSegments = clamped(speech.map {
                SpeakerSegment(start: Double($0.startTime), end: Double($0.endTime), speaker: me)
            }, samples: mic.count)
            log("microfono: \(speech.count) segmenti di parlato")
        }

        struct TrackJob {
            let audio: [Float]
            let window: SpeechWindow
            let segments: [SpeakerSegment]
            let defaultSpeaker: String
            var duration: Double { window.end - window.start }
        }
        struct JobResult {
            var text = ""
            var turns: [AssembledTurn] = []
            var words: [AttributedWord] = []
        }
        let jobs = MeetingAssembler.speechWindows(sysSegments).map { TrackJob(audio: sys, window: $0, segments: sysSegments, defaultSpeaker: "\(speakerWord) 1") }
            + MeetingAssembler.speechWindows(micSegments).map { TrackJob(audio: mic, window: $0, segments: micSegments, defaultSpeaker: me) }
        var results = [JobResult](repeating: JobResult(), count: jobs.count)

        if !jobs.isEmpty {
            log("OVERHEARD_PHASE loadingModel")
            let asr = try await CohereV2Model.load(modelSpec.modelId)
            let total = jobs.reduce(0) { $0 + $1.duration }
            var processed = 0.0, percent = 0
            log("OVERHEARD_PROGRESS 0")

            func run(_ i: Int, languageHint: String?) {
                let job = jobs[i]
                defer {
                    processed += job.duration
                    let next = min(100, Int(processed / total * 100))
                    if next > percent { percent = next; log("OVERHEARD_PROGRESS \(percent)") }
                }
                let (clipSamples, clipStart) = sliceAudio(job.audio, window: job.window)
                guard !clipSamples.isEmpty else { return }
                let out = asr.transcribeDetailed(
                    audio: clipSamples, sampleRate: sampleRate, language: languageHint,
                    mode: transcriptMode, wordTimestamps: true)
                let text = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !MeetingAssembler.isHallucination(text, duration: job.duration) else {
                    results[i] = JobResult()
                    return
                }
                if out.words.isEmpty {
                    let speaker = MeetingAssembler.dominantSpeaker(
                        start: job.window.start, end: job.window.end, segments: job.segments, fallback: job.defaultSpeaker)
                    results[i] = JobResult(text: text, turns: [AssembledTurn(start: job.window.start, end: job.window.end, speaker: speaker, text: text)])
                } else {
                    let words = MeetingAssembler.attributeWords(
                        out.words, clipStart: clipStart, segments: job.segments, fallbackSpeaker: job.defaultSpeaker)
                    results[i] = JobResult(text: text, turns: MeetingAssembler.subTurns(from: words, pauseSplit: 1.6), words: words)
                }
            }

            if CohereV2ProcessorConfig.normalizeLanguageCode(languageArg) != nil {
                for i in jobs.indices { run(i, languageHint: languageArg) }
            } else {
                // Lingua automatica: prima le finestre >= 2,5 s (con contesto), poi la lingua dominante della riunione
                // vale per gli spezzoni brevi e per le finestre lunghe uscite in un'altra lingua (es. portoghese su parlato italiano).
                let long = jobs.indices.filter { jobs[$0].duration >= 2.5 }
                for i in long { run(i, languageHint: nil) }
                if let dominant = MeetingAssembler.detectDominantLanguage(from: long.map { results[$0].text }) {
                    let strays = long.filter {
                        MeetingAssembler.detectDominantLanguage(from: [results[$0].text]).map { $0 != dominant } ?? false
                    }
                    log("lingua dominante: \(dominant), \(strays.count) finestre ritrascritte")
                    for i in strays { run(i, languageHint: dominant) }
                    for i in jobs.indices where jobs[i].duration < 2.5 { run(i, languageHint: dominant) }
                } else {
                    for i in jobs.indices where jobs[i].duration < 2.5 { run(i, languageHint: nil) }
                }
            }
        }

        let finalTurns = MeetingAssembler.mergeChronologically(results.flatMap(\.turns))
        let allWords = results.flatMap(\.words).sorted { $0.start < $1.start }
        log(String(format: "trascritti %d interventi (%d parole allineate) in %.1fs",
                   finalTurns.count, allWords.count, Date().timeIntervalSince(t0)))

        if let wordsJSONPath {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(allWords).write(to: URL(fileURLWithPath: wordsJSONPath), options: .atomic)
        }

        print(MeetingAssembler.formatMarkdown(finalTurns), terminator: "")
    } catch {
        log("errore: \(error.localizedDescription)")
        exitCode = 1
    }
    done.signal()
}
done.wait()
exit(exitCode)
