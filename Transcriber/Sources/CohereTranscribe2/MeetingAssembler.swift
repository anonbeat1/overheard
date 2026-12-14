import Foundation
import NaturalLanguage

public struct SpeakerSegment: Sendable, Equatable {
    public var start: Double
    public var end: Double
    public var speaker: String

    public init(start: Double, end: Double, speaker: String) {
        self.start = start
        self.end = end
        self.speaker = speaker
    }
}

public struct SpeechWindow: Sendable, Equatable {
    public let start: Double
    public let end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

public struct AttributedWord: Sendable, Equatable, Codable {
    public let word: String
    public let start: Double
    public let end: Double
    public let speaker: String
    public let hasLeadingSpace: Bool

    public init(word: String, start: Double, end: Double, speaker: String, hasLeadingSpace: Bool = true) {
        self.word = word
        self.start = start
        self.end = end
        self.speaker = speaker
        self.hasLeadingSpace = hasLeadingSpace
    }
}

public struct AssembledTurn: Sendable, Equatable {
    public var start: Double
    public var end: Double
    public let speaker: String
    public var text: String

    public init(start: Double, end: Double, speaker: String, text: String) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
    }
}

public enum MeetingAssembler {
    public static let hallucinations: Set<String> = [
        "grazie", "grazie a tutti", "grazie mille", "grazie per la visione",
        "sottotitoli a cura di qtss", "ciao", "thank you", "thanks for watching",
        "mm-hmm", "mhm", "uh-huh", "uh", "um", "eh", "ah", "hm", "hmm",
    ]

    /// Riconosce la lingua dominante del meeting dai primi interventi lunghi (per evitare che spezzoni < 2,5 s
    /// senza contesto in modalità `--language auto` vengano interpretati in alfabeti estranei come CJK).
    public static func detectDominantLanguage(from texts: [String]) -> String? {
        let sample = texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard sample.count >= 24 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        let map: [NLLanguage: String] = [
            .arabic: "ar", .german: "de", .greek: "el", .english: "en",
            .spanish: "es", .french: "fr", .italian: "it", .japanese: "ja",
            .korean: "ko", .dutch: "nl", .polish: "pl", .portuguese: "pt",
            .vietnamese: "vi", .simplifiedChinese: "zh", .traditionalChinese: "zh",
        ]
        return map[dominant]
    }

    /// Assorbe micro-frammenti isolati della diarizzazione (< `minPiece`) nel parlante adiacente.
    public static func smoothDiarization(
        _ segments: [SpeakerSegment],
        minPiece: Double = 0.5,
        mergeGap: Double = 0.8
    ) -> [SpeakerSegment] {
        var sorted = segments.sorted { $0.start < $1.start }
        for i in sorted.indices.dropFirst()
        where sorted[i].end - sorted[i].start < minPiece && sorted[i].start - sorted[i - 1].end < mergeGap {
            sorted[i].speaker = sorted[i - 1].speaker
        }
        var merged: [SpeakerSegment] = []
        for seg in sorted {
            if var last = merged.last, last.speaker == seg.speaker, seg.start - last.end <= 0.15 {
                last.end = max(last.end, seg.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(seg)
            }
        }
        return merged
    }

    /// Raggruppa segmenti di parlato vicini in finestre contigue fino a `maxWindow` secondi (<= 35s nativi di Cohere v2),
    /// mantenendo il contesto conversazionale completo anche attraverso cambi di parlante.
    public static func speechWindows(
        _ segments: [SpeakerSegment],
        maxWindow: Double = 32.0,
        mergeGap: Double = 2.0,
        minDuration: Double = 0.4
    ) -> [SpeechWindow] {
        let sorted = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var raw: [SpeechWindow] = []
        for seg in sorted {
            if let last = raw.last, seg.start - last.end < mergeGap, max(last.end, seg.end) - last.start <= maxWindow {
                raw[raw.count - 1] = SpeechWindow(start: last.start, end: max(last.end, seg.end))
            } else if seg.end - seg.start > maxWindow {
                var cursor = seg.start
                while cursor < seg.end {
                    let next = min(cursor + maxWindow, seg.end)
                    raw.append(SpeechWindow(start: cursor, end: next))
                    cursor = next
                }
            } else {
                raw.append(SpeechWindow(start: seg.start, end: seg.end))
            }
        }
        return raw.filter { $0.end - $0.start >= minDuration }
    }

    /// Assegna il parlante con maggiore sovrapposizione temporale su `[start, end]`, o il più vicino.
    public static func dominantSpeaker(
        start: Double,
        end: Double,
        segments: [SpeakerSegment],
        fallback: String
    ) -> String {
        guard !segments.isEmpty else { return fallback }
        var overlapBySpeaker: [String: Double] = [:]
        for seg in segments {
            let overlap = min(end, seg.end) - max(start, seg.start)
            if overlap > 0 {
                overlapBySpeaker[seg.speaker, default: 0] += overlap
            }
        }
        if let best = overlapBySpeaker.max(by: { $0.value < $1.value }), best.value > 0 {
            return best.key
        }
        let mid = (start + end) * 0.5
        let nearest = segments.min { a, b in
            distance(of: mid, to: a) < distance(of: mid, to: b)
        }
        return nearest?.speaker ?? fallback
    }

    private static func distance(of point: Double, to seg: SpeakerSegment) -> Double {
        if point < seg.start { return seg.start - point }
        if point > seg.end { return point - seg.end }
        return 0
    }

    /// Converte le parole con timestamp relativi alla clip in parole con timestamp assoluti e parlante attribuito.
    public static func attributeWords(
        _ words: [CohereV2TimedWord],
        clipStart: Double,
        segments: [SpeakerSegment],
        fallbackSpeaker: String
    ) -> [AttributedWord] {
        words.map { w in
            let absStart = clipStart + w.start
            let absEnd = max(absStart, clipStart + w.end)
            let who = dominantSpeaker(start: absStart, end: absEnd, segments: segments, fallback: fallbackSpeaker)
            return AttributedWord(
                word: w.word, start: absStart, end: absEnd,
                speaker: who, hasLeadingSpace: w.hasLeadingSpace)
        }
    }

    public static func isHallucination(_ text: String, duration: Double) -> Bool {
        guard duration < 2.0 else { return false }
        let cleaned = text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: .punctuationCharacters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return hallucinations.contains(cleaned)
    }

    /// Raggruppa le parole di una traccia in sotto-interventi (spezzando su cambio parlante o pause >= `pauseSplit`),
    /// così gli interventi sull'altra traccia (es. microfono) si inseriscono nell'ordine cronologico esatto.
    public static func subTurns(
        from words: [AttributedWord],
        pauseSplit: Double = 1.2
    ) -> [AssembledTurn] {
        var out: [AssembledTurn] = []
        for w in words {
            let token = w.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { continue }
            if var last = out.last,
               last.speaker == w.speaker,
               w.start - last.end < pauseSplit {
                last.text += (w.hasLeadingSpace ? " " : "") + token
                last.end = max(last.end, w.end)
                out[out.count - 1] = last
            } else {
                out.append(AssembledTurn(start: w.start, end: w.end, speaker: w.speaker, text: token))
            }
        }
        return out
    }

    /// Unisce e ordina cronologicamente i sotto-interventi di call + microfono, accorpando interventi consecutivi
    /// dello stesso parlante quando nessun altro ha parlato nel frattempo.
    public static func mergeChronologically(
        _ turns: [AssembledTurn],
        maxSameSpeakerGap: Double = 6.0
    ) -> [AssembledTurn] {
        let valid = turns
            .filter { !$0.text.isEmpty && $0.text.contains(where: \.isLetter) }
            .sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        var merged: [AssembledTurn] = []
        var latestOtherEnd: [String: Double] = [:]
        var maxEndSoFar: Double = -.infinity
        var maxEndSpeaker: String = ""

        for t in valid {
            let otherSpokeUntil = maxEndSpeaker == t.speaker
                ? (latestOtherEnd.filter { $0.key != t.speaker }.map(\.value).max() ?? -.infinity)
                : maxEndSoFar
            if var last = merged.last,
               last.speaker == t.speaker,
               t.start - last.end <= maxSameSpeakerGap,
               otherSpokeUntil <= last.end + 0.3 {
                let needsSpace = !(last.text.last.map(Self.isCJK) == true && t.text.first.map(Self.isCJK) == true)
                last.text += (needsSpace ? " " : "") + t.text
                last.end = max(last.end, t.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(t)
            }
            latestOtherEnd[t.speaker] = max(latestOtherEnd[t.speaker] ?? -.infinity, t.end)
            if t.end >= maxEndSoFar {
                maxEndSoFar = t.end
                maxEndSpeaker = t.speaker
            }
        }
        return merged
    }

    public static func stamp(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    public static func formatMarkdown(_ turns: [AssembledTurn]) -> String {
        guard !turns.isEmpty else { return "" }
        return turns.map { "**[\(stamp($0.start))] \($0.speaker):** \($0.text)" }.joined(separator: "\n\n") + "\n"
    }

    private static func isCJK(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
        }
    }
}
