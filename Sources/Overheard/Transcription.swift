// Trascrizione nell'app, dopo lo stop: ElevenLabs Scribe v2 (chiave nel Portachiavi) oppure, se scelto
// "Sul Mac", ~/.local/bin/meeting-transcriber (Cohere Transcribe 2 / Nano) se installato. Scrive transcript.md nel formato
// "**[mm:ss] Parlante:** testo" letto da TranscriptWindow, dai riassunti e dal server MCP.
// Mentre lavora tiene un file .transcribing, così altri strumenti che leggono ~/Meetings non lo trascrivono in parallelo.
import AVFoundation
import Foundation
import Security

// MARK: - Impostazioni condivise

enum Prefs {
    static var myName: String {
        let n = UserDefaults.standard.string(forKey: "myName")?.trimmingCharacters(in: .whitespaces) ?? ""
        return n.isEmpty ? "Io" : n
    }

    /// Etichetta personale per la sorgente (meet / teams / slack / altro), es. il nome dell'azienda. Vuota = solo il nome dell'app.
    static func label(_ source: String) -> String {
        UserDefaults.standard.string(forKey: "label.\(source)")?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// Riduzione dell'eco sul microfono (per chi usa gli altoparlanti); di default attiva
    static var echoReduction: Bool { UserDefaults.standard.object(forKey: "echoReduction") as? Bool ?? true }

    /// Isolamento vocale sul microfono a fine registrazione (tastiera, ventole, rumori). Di default spento:
    /// con le casse l'eco isolata sfugge di più a EchoGate e finisce nel transcript come parole tue
    static var voiceIsolation: Bool { UserDefaults.standard.object(forKey: "voiceIsolation") as? Bool ?? false }

    /// Lingua delle riunioni ("it", "en"…); vuota = automatica (riconosciuta sia da ElevenLabs sia da Cohere Transcribe 2)
    static var language: String { UserDefaults.standard.string(forKey: "language") ?? "" }

    /// Variante di Cohere Transcribe 2 sul Mac: "2b" (default, massima precisione) oppure "nano" (450M, leggero e veloce)
    static var localModel: String {
        let m = UserDefaults.standard.string(forKey: "local.model") ?? "2b"
        return m == "nano" ? "nano" : "2b"
    }

    /// Stile di trascrizione: false = clean (rimuove intercalari ed esitazioni, default), true = verbatim (parola per parola)
    static var verbatim: Bool { UserDefaults.standard.bool(forKey: "transcript.verbatim") }

    /// Lingua dell'interfaccia e il suo nome in inglese, per dire all'AI in che lingua scrivere
    static var uiLanguage: String { Bundle.main.preferredLocalizations.first ?? "en" }
    static var uiLanguageName: String { Locale(identifier: "en").localizedString(forLanguageCode: uiLanguage) ?? "English" }

    static var keyterms: [String] {
        (UserDefaults.standard.string(forKey: "keyterms") ?? "")
            .split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Chiave ElevenLabs nel Portachiavi di macOS (non in chiaro su disco).
enum Keychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.anonbeat.overheard",
        kSecAttrAccount as String: "elevenlabs-api-key",
    ]

    static var elevenLabsKey: String? {
        read(service: query[kSecAttrService as String] as! String)
            ?? (try? String(contentsOf: fileURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    static func read(service: String) -> String? {
        var q = query
        q[kSecAttrService as String] = service
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Ripiego se il Portachiavi rifiuta (es. voce creata da una build firmata diversamente, che questa app non può toccare)
    private static let fileURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Overheard/elevenlabs.key")

    /// Se c'è una chiave salvata, senza leggere il Portachiavi (che con una firma ad-hoc chiede il permesso a ogni build).
    static var hasElevenLabsKey: Bool { UserDefaults.standard.bool(forKey: "hasElevenLabsKey") }

    /// nil = salvata; altrimenti il motivo
    @discardableResult
    static func setElevenLabsKey(_ key: String?) -> String? {
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: fileURL)
        UserDefaults.standard.set(false, forKey: "hasElevenLabsKey")
        guard let key, !key.isEmpty else { return nil }
        let data = Data(key.utf8)
        var q = query
        q[kSecValueData as String] = data
        var status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) }
        if status != errSecSuccess || elevenLabsKey != key {
            // file leggibile solo dall'utente
            let dir = fileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: fileURL.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                return String(localized: "Portachiavi errore \(status), e file non scrivibile")
            }
        }
        let ok = elevenLabsKey == key
        UserDefaults.standard.set(ok, forKey: "hasElevenLabsKey")
        return ok ? nil : String(localized: "Portachiavi errore \(status)")
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Trascrizione

enum TranscriptionError: LocalizedError {
    case message(String)
    /// Un tool esterno è fallito: messaggio per l'utente e stderr completo per la segnalazione.
    case tool(message: String, stderr: String)
    var errorDescription: String? {
        switch self {
        case let .message(m): return m
        case let .tool(m, _): return m
        }
    }
}

enum TranscriptionPhase: String {
    case preparing, identifyingSpeakers, loadingModel, transcribing, uploading, processing, saving
}

@MainActor
final class LiveTranscriptions: ObservableObject {
    static let shared = LiveTranscriptions()

    struct Attempt {
        let id = UUID()
        var phase: TranscriptionPhase = .preparing
        var percent: Int?
    }

    @Published private(set) var attempts: [String: Attempt] = [:]

    func begin(_ path: String, marker: URL) -> UUID? {
        guard attempts[path] == nil, !FileManager.default.fileExists(atPath: marker.path) else { return nil }
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        let attempt = Attempt()
        attempts[path] = attempt
        return attempt.id
    }

    func update(_ path: String, id: UUID, phase: TranscriptionPhase, percent: Int? = nil, fromUpload: Bool = false) {
        guard var attempt = attempts[path], attempt.id == id else { return }
        // URLSession callbacks already queued when the request completed cannot overwrite a later phase.
        if fromUpload, attempt.phase != .uploading { return }
        if attempt.phase == phase, let previous = attempt.percent, (percent ?? -1) <= previous { return }
        guard attempt.phase != phase || attempt.percent != percent else { return }
        attempt.phase = phase
        attempt.percent = percent
        attempts[path] = attempt
    }

    func finish(_ path: String, id: UUID, marker: URL) {
        guard attempts[path]?.id == id else { return }
        try? FileManager.default.removeItem(at: marker)
        attempts[path] = nil
    }
}

private final class TranscriptionUpload: NSObject, URLSessionTaskDelegate {
    let path: String
    let id: UUID
    let bodySize: Int64

    init(path: String, id: UUID, bodySize: Int) {
        self.path = path
        self.id = id
        self.bodySize = Int64(bodySize)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let expected = totalBytesExpectedToSend > 0 ? totalBytesExpectedToSend : bodySize
        let complete = totalBytesSent >= expected
        let percent = !complete && totalBytesExpectedToSend > 0
            ? Int(Double(totalBytesSent) / Double(expected) * 100) : nil
        Task { @MainActor in
            LiveTranscriptions.shared.update(path, id: id, phase: complete ? .processing : .uploading,
                                             percent: percent, fromUpload: true)
        }
    }
}

enum Transcriber {
    /// meeting-transcriber incluso nell'app (Resources/transcriber); in sviluppo anche ~/.local/bin
    static var localTool: String {
        let bundled = Bundle.main.resourceURL!.appendingPathComponent("transcriber/meeting-transcriber").path
        return FileManager.default.isExecutableFile(atPath: bundled) ? bundled : "\(home)/.local/bin/meeting-transcriber"
    }

    /// Un .transcribing rimasto da un'app chiusa o andata in crash a metà trascrizione blocca la riunione per
    /// sempre (cloud, pulizia, aggiornamenti in primo piano). All'avvio nessuna trascrizione di questa app è
    /// in corso: si tolgono i segni più vecchi di 6 ore (un altro strumento che sta trascrivendo ora resta intatto).
    static func clearStaleMarkers(now: Date = Date(), root: URL = URL(fileURLWithPath: "\(home)/Meetings")) {
        let fm = FileManager.default
        for dir in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let marker = dir.appendingPathComponent(".transcribing")
            guard let modified = (try? marker.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(modified) > 6 * 3600 else { continue }
            try? fm.removeItem(at: marker)
        }
    }

    /// Trascrive la cartella e scrive transcript.md (o transcript.error). Ritorna l'esito per la notifica.
    static func run(dir: URL, engine: String, retry: Bool = false) async -> Result<Void, Error> {
        // The audio may have been freed to the cloud after this meeting was queued. Say so, and write no
        // transcript.error: that file would stop the automatic retry once the audio is back.
        if CloudSync.hasArchivedAudio(dir) {
            return .failure(TranscriptionError.message(String(localized: "Audio archiviato nel cloud")))
        }
        let marker = dir.appendingPathComponent(".transcribing")
        let path = dir.standardizedFileURL.path
        guard let id = await LiveTranscriptions.shared.begin(path, marker: marker) else {
            return .failure(TranscriptionError.message(String(localized: "Trascrizione in corso…")))
        }
        if retry { try? FileManager.default.removeItem(at: dir.appendingPathComponent("transcript.error")) }
        let result = await transcribe(dir: dir, engine: engine, path: path, id: id)
        await LiveTranscriptions.shared.finish(path, id: id, marker: marker)
        return result
    }

    private static func transcribe(dir: URL, engine: String, path: String, id: UUID) async -> Result<Void, Error> {
        do {
            let md: String
            var used = engine == "local" ? "local" : "elevenlabs"
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("engine"))
            if engine == "local" {
                md = try await local(dir, path: path, id: id)
            } else if let key = Keychain.elevenLabsKey {
                do {
                    md = try await elevenLabs(dir, key: key, path: path, id: id)
                } catch {
                    used = "fallback"
                    // rete/credito/chiave: ripiega sul Mac solo se i modelli ci sono, altrimenti l'errore vero è quello di ElevenLabs
                    guard LocalModels.isReady(), FileManager.default.isExecutableFile(atPath: localTool) else { throw error }
                    await LiveTranscriptions.shared.update(path, id: id, phase: .preparing)
                    md = String(localized: "_Trascrizione locale (ElevenLabs non disponibile: \(error.localizedDescription))._\n\n") + (try await local(dir, path: path, id: id))
                }
            } else {
                throw TranscriptionError.message(String(localized: "Chiave ElevenLabs non impostata (Impostazioni)"))
            }
            await LiveTranscriptions.shared.update(path, id: id, phase: .saving)
            var head: [String] = []
            if let title = Meeting.at(dir).title { head.append(String(localized: "Titolo: \(title)")) }
            let invited = MeetingCalendar.attendees(dir)
            if !invited.isEmpty { head.append(String(localized: "Invitati: \(invited.joined(separator: ", "))")) }
            let marks = Bookmarks.load(dir)
            if !marks.isEmpty { head.append(String(localized: "Momenti segnati: ") + marks.map { "[\(Summarizer.stamp($0))]" }.joined(separator: ", ")) }
            let top = head.isEmpty ? "" : head.joined(separator: "\n") + "\n\n"
            try "# Transcript — \(dir.lastPathComponent)\n\n\(top)\(md)".write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
            try? CloudProvenance.record(dir.appendingPathComponent("transcript.md"))
            do {
                try (used + "\n").write(to: dir.appendingPathComponent("engine"), atomically: true, encoding: .utf8) // per il badge
                try CloudProvenance.record(dir.appendingPathComponent("engine"))
            } catch { /* Leave the file untrusted on failure. */ }
            NotesExport.exportIfEnabled(dir)
            Task.detached { await Summarizer.runIfEnabled(dir) } // riassunto e cose da fare, poi riesporta la nota
            return .success(())
        } catch {
            ErrorReports.record(kind: "transcription", error: error, folder: dir, engine: engine)
            do {
                try (error.localizedDescription + "\n").write(to: dir.appendingPathComponent("transcript.error"), atomically: true, encoding: .utf8)
                try CloudProvenance.record(dir.appendingPathComponent("transcript.error"))
            } catch { /* Leave the file untrusted on failure. */ }
            return .failure(error)
        }
    }

    /// Riscrive transcript.md con il nuovo nome (righe "] Vecchio:**" e la riga "Partecipanti:"); ritorna il nuovo testo
    @discardableResult
    static func renameSpeaker(in dir: URL, from old: String, to name: String) -> String? {
        let url = dir.appendingPathComponent("transcript.md")
        guard var md = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        md = md.replacingOccurrences(of: "] \(old):**", with: "] \(name):**")
        md = md.components(separatedBy: "\n").map { l in
            guard let prefix = ["Partecipanti:", "Participants:"].first(where: l.hasPrefix) else { return l }
            return prefix + " " + l.dropFirst(prefix.count).split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .map { $0 == old ? name : $0 }.joined(separator: ", ")
        }.joined(separator: "\n")
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
            try CloudProvenance.record(url)
        } catch { /* Leave the file untrusted on failure. */ }
        NotesExport.exportIfEnabled(dir)
        return md
    }

    /// "Partecipanti: …" + nota sulle voci non riconosciute, in cima al transcript
    static func participantsHeader(_ speakers: [String]) -> String {
        let present = Set(speakers.filter { !$0.isEmpty }).sorted()
        return String(localized: "Partecipanti: ") + present.map { $0 == Prefs.myName ? String(localized: "\($0) (microfono)") : $0 }.joined(separator: ", ") + "\n"
            + String(localized: "_Parlante N = voci della call, riconosciute automaticamente (l'etichetta non è il nome reale)._") + "\n\n"
    }

    /// Oltre questa durata il tool locale riceve la riunione a blocchi: una registrazione di ore lo mandava in crash (std::overflow_error).
    static let chunkThreshold: Double = 90 * 60
    static let chunkLength: Double = 30 * 60
    static let retryChunkLength: Double = 10 * 60

    /// Intervalli (inizio, durata) in secondi che coprono `total` a blocchi di `length`. Un resto di meno di 1/4 di blocco si unisce all'ultimo.
    static func chunkRanges(total: Double, length: Double) -> [(start: Double, length: Double)] {
        guard total > 0, length > 0 else { return [] }
        var out: [(Double, Double)] = []
        var t = 0.0
        while t < total {
            let rest = total - t
            let len = rest < length * 1.25 ? rest : length
            out.append((t, len))
            t += len
        }
        return out
    }

    /// Sposta di `offset` secondi i tempi "**[mm:ss] Chi:**" di un transcript a blocchi.
    static func shiftStamps(_ md: String, by offset: Double) -> String {
        guard offset > 0 else { return md }
        let pattern = try! Regex(#"^\*\*\[([0-9:]+)\]"#)
        return md.components(separatedBy: "\n").map { line in
            guard let m = line.firstMatch(of: pattern), let r = m.output[1].range else { return line }
            let t = String(line[r]).split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            return line.replacingCharacters(in: r, with: stamp(t + offset))
        }.joined(separator: "\n")
    }

    /// Soglia RMS (su 100 ms, campioni ±1) sotto cui un tratto è silenzio: circa -50 dBFS.
    static let silenceRMS: Float = 0.003
    /// Pause più lunghe di così vengono tagliate: non si trascrivono. Quelle più brevi restano (fanno parte del parlato).
    static let silenceCut: Double = 60
    static let segmentPad: Double = 1

    /// Tratti (inizio, fine) in secondi in cui call o mic hanno audio. Le pause sotto `silenceCut` non spezzano il tratto.
    static func speechSegments(sys: [Float], mic: [Float], rate: Int = 16000) -> [(start: Double, end: Double)] {
        let frame = rate / 10
        let count = (max(sys.count, mic.count) + frame - 1) / frame
        func loud(_ x: [Float], _ i: Int) -> Bool {
            let a = i * frame, b = min(a + frame, x.count)
            guard a < b else { return false }
            var sum: Float = 0
            for k in a..<b { sum += x[k] * x[k] }
            return (sum / Float(b - a)).squareRoot() > silenceRMS
        }
        let maxGap = Int(silenceCut * 10)
        var out: [(Int, Int)] = []
        var lastLoud = -maxGap - 1
        for i in 0..<count where loud(sys, i) || loud(mic, i) {
            if let last = out.last, i - lastLoud <= maxGap { out[out.count - 1] = (last.0, i + 1) } else { out.append((i, i + 1)) }
            lastLoud = i
        }
        let total = Double(max(sys.count, mic.count)) / Double(rate)
        return out.map { (max(0, Double($0.0) / 10 - segmentPad), min(total, Double($0.1) / 10 + segmentPad)) }
    }

    /// Pause senza parlato lunghe almeno così sono elencate nel transcript.
    static let silenceReportMin: Double = 120

    /// Tratti (inizio, fine) senza interventi: dal prossimo intervento alla fine dell'ultimo (stimato a ~2,5 parole/s),
    /// più l'inizio prima del primo intervento e la coda dopo l'ultimo.
    static func silentGaps(_ lines: [TranscriptLine], total: Double, minimum: Double = silenceReportMin) -> [(start: Double, end: Double)] {
        let turns = lines.filter { !$0.speaker.isEmpty }.sorted { $0.seconds < $1.seconds }
        guard total > 0 else { return [] }
        guard !turns.isEmpty else { return total >= minimum ? [(0, total)] : [] }
        var out: [(Double, Double)] = []
        var cursor = 0.0
        for t in turns {
            if t.seconds - cursor >= minimum { out.append((cursor, t.seconds)) }
            cursor = max(cursor, t.seconds + Double(t.text.split(separator: " ").count) / 2.5)
        }
        if total - cursor >= minimum { out.append((cursor, total)) }
        return out
    }

    /// Intestazione + eventuale nota sui silenzi + testo. Le note stanno nello stesso blocco dell'intestazione, così il parser le tratta come intestazione.
    static func assemble(_ md: String, total: Double, notes: [String] = []) -> String {
        let lines = TranscriptLine.parse(md)
        var all = notes
        let gaps = silentGaps(lines, total: total)
        if !gaps.isEmpty {
            let list = gaps.map { "\(stamp($0.start))–\(stamp($0.end))" }.joined(separator: ", ")
            all.append(String(localized: "_Nessun parlato rilevato tra: \(list)._"))
        }
        var head = String(participantsHeader(lines.map(\.speaker)).dropLast())
        for n in all { head += n + "\n" }
        return head + "\n" + md
    }

    /// Il tool che muore con un'eccezione C++ non lascia un messaggio utile: lo spieghiamo.
    static func friendlyToolError(_ raw: String) -> String {
        raw.contains("libc++abi") || raw.contains("terminating") || raw.contains("Terminating app") || raw.contains("E5RT") || raw.contains("IOSurface")
            ? String(localized: "Il trascrittore sul Mac si è interrotto (registrazione troppo lunga?). Riprova o usa ElevenLabs nelle Impostazioni.")
            : raw
    }

    /// `language`: quella scelta nelle Impostazioni, "auto" per file e link importati o se automatica (la riconosce Cohere Transcribe 2)
    private static func toolArguments(_ dir: URL, language: String) -> [String] {
        [dir.path, "--me", Prefs.myName, "--speaker", String(localized: "Parlante"), "--language", language,
         "--model", Prefs.localModel, "--mode", Prefs.verbatim ? "verbatim" : "clean"]
    }

    /// Lancia meeting-transcriber e ritorna il markdown dei turni (senza intestazione partecipanti).
    /// Fasi e percentuale arrivano su stderr; `block` (indice, quanti) riporta la percentuale di un blocco su tutta la riunione.
    private static func runTool(_ arguments: [String], path: String, id: UUID, block: (index: Int, count: Int) = (0, 1)) async throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: localTool)
        p.arguments = arguments
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let stdout = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }
        var lines: [String] = []
        for try await line in err.fileHandleForReading.bytes.lines {
            let parts = line.split(separator: " ")
            if parts.first == "OVERHEARD_PHASE", parts.count == 2,
               let phase = TranscriptionPhase(rawValue: String(parts[1])),
               phase == .identifyingSpeakers || phase == .loadingModel {
                await LiveTranscriptions.shared.update(path, id: id, phase: phase)
            } else if parts.first == "OVERHEARD_PROGRESS", parts.count == 2,
                      let percent = Int(parts[1]), (0...100).contains(percent) {
                let overall = (block.index * 100 + percent) / max(1, block.count)
                await LiveTranscriptions.shared.update(path, id: id, phase: .transcribing, percent: overall)
            } else if !line.isEmpty {
                lines.append(line)
            }
        }
        let data = await stdout.value
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let msg = lines.joined(separator: "\n")
            // la riga che dice cosa è successo, non l'ultima (spesso una parentesi dello stack)
            let key = lines.first { $0.contains("libc++abi") || $0.contains("Terminating app") || $0.contains("fatal error") } ?? lines.last
            throw TranscriptionError.tool(message: friendlyToolError(key ?? String(localized: "meeting-transcriber fallito")), stderr: msg)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func local(_ dir: URL, path: String, id: UUID) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: localTool) else {
            throw TranscriptionError.message(String(localized: "Trascrizione sul Mac non installata (\(localTool))"))
        }
        let sysURL = dir.appendingPathComponent("recording.wav")
        let micURL = dir.appendingPathComponent("mic.wav")
        let sys = FileManager.default.fileExists(atPath: sysURL.path) ? try read16kMono(sysURL) : []
        var mic = FileManager.default.fileExists(atPath: micURL.path) ? try read16kMono(micURL) : []
        if Prefs.echoReduction, !mic.isEmpty, !sys.isEmpty { mic = EchoGate.clean(mic: mic, sys: sys).out }
        let total = Double(max(sys.count, mic.count)) / 16000
        let language = (Meeting.at(dir).source == "import" || Prefs.language.isEmpty) ? "auto" : Prefs.language

        let segments = speechSegments(sys: sys, mic: mic)
        guard !segments.isEmpty else { throw TranscriptionError.message(String(localized: "Nessun parlato rilevato: la registrazione è silenziosa.")) }
        let whole = segments.count == 1 && segments[0].start < 2 && total - segments[0].end < 2
        if whole && total <= chunkThreshold {
            var arguments = toolArguments(dir, language: language)
            let clean = FileManager.default.temporaryDirectory.appendingPathComponent("overheard-mic-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: clean) }
            if Prefs.echoReduction, !mic.isEmpty {
                try writeWav(mic, to: clean)
                arguments += ["--mic", clean.path]
            }
            do {
                return assemble(try await runTool(arguments, path: path, id: id), total: total)
            } catch {
                // Crash del tool su un file che non pensavamo troppo lungo: un ultimo tentativo a blocchi corti
                guard total > retryChunkLength * 2, error.localizedDescription == friendlyToolError("libc++abi") else { throw error }
                return try await localChunked(sys: sys, mic: mic, segments: segments, length: retryChunkLength, total: total, language: language, path: path, id: id)
            }
        }
        return try await localChunked(sys: sys, mic: mic, segments: segments, length: chunkLength, total: total, language: language, path: path, id: id)
    }

    /// Trascrive solo i tratti con audio, a blocchi (cartelle temporanee con call e mic tagliati), e riunisce il testo con i tempi originali.
    private static func localChunked(sys: [Float], mic: [Float], segments: [(start: Double, end: Double)], length: Double, total: Double,
                                     language: String, path: String, id: UUID) async throws -> String {
        let rate = 16000
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("overheard-chunks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        var parts: [String] = []
        let blocks = segments.flatMap { seg in chunkRanges(total: seg.end - seg.start, length: length).map { (start: seg.start + $0.start, len: $0.length) } }
        for (index, (start, len)) in blocks.enumerated() {
            let a = Int(start * Double(rate)), b = Int((start + len) * Double(rate))
            func slice(_ x: [Float]) -> [Float] { a < x.count ? Array(x[a..<min(b, x.count)]) : [] }
            let s = slice(sys), m = slice(mic)
            let sub = work.appendingPathComponent("\(Int(start))")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            try writeWav(s.isEmpty ? [Float](repeating: 0, count: m.count) : s, to: sub.appendingPathComponent("recording.wav"))
            if !m.isEmpty { try writeWav(m, to: sub.appendingPathComponent("mic.wav")) }
            let md = try await runTool(toolArguments(sub, language: language), path: path, id: id, block: (index, blocks.count))
            try? FileManager.default.removeItem(at: sub)
            parts.append(shiftStamps(md.trimmingCharacters(in: .whitespacesAndNewlines), by: start))
        }
        let md = parts.filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
        return assemble(md, total: total, notes: [String(localized: "_Registrazione lunga o con lunghe pause: trascritta a blocchi, saltando i silenzi. Le etichette dei parlanti possono cambiare da un blocco all'altro._")])
    }

    // MARK: ElevenLabs

    /// Messaggio leggibile per una risposta di ElevenLabs non riuscita (nil se ok)
    static func apiError(_ data: Data, _ resp: URLResponse?) -> String? {
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 200 else { return nil }
        // {"detail": {"status": "missing_permissions", "message": "..."}} oppure {"detail": "..."}
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let detail = json?["detail"]
        let code = (detail as? [String: Any])?["status"] as? String ?? ""
        let message = (detail as? [String: Any])?["message"] as? String ?? detail as? String ?? String(decoding: data.prefix(300), as: UTF8.self)
        switch (status, code) {
        case (_, "missing_permissions"): return String(localized: "La chiave ElevenLabs non ha il permesso Speech to Text: abilitalo su elevenlabs.io → API Keys")
        case (_, "quota_exceeded"): return String(localized: "Credito ElevenLabs esaurito")
        case (401, _), (_, "invalid_api_key"): return String(localized: "Chiave ElevenLabs non valida: controlla di averla copiata intera")
        default: return String(localized: "ElevenLabs HTTP \(status): \(message)")
        }
    }

    /// Prova la chiave con un secondo di silenzio (costo trascurabile); nil se funziona, altrimenti il motivo
    static func testElevenLabs(key: String) async -> String? {
        var wav = Data("RIFF".utf8), rate: UInt32 = 16000, n: UInt32 = 16000 * 2
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        le(UInt32(36 + n)); wav.append(Data("WAVEfmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1))
        le(rate); le(rate * 2); le(UInt16(2)); le(UInt16(16)); wav.append(Data("data".utf8)); le(n)
        wav.append(Data(count: Int(n)))
        var req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        let boundary = "mr-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"model_id\"\r\n\r\nscribe_v2\r\n".utf8)
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"test.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        do {
            let (data, resp) = try await URLSession.shared.upload(for: req, from: body)
            return apiError(data, resp)
        } catch {
            return String(localized: "ElevenLabs non raggiungibile: \(error.localizedDescription)")
        }
    }

    private static func elevenLabs(_ dir: URL, key: String, path: String, id: UUID) async throws -> String {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mr-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let mic = dir.appendingPathComponent("mic.wav")
        let hasMic = FileManager.default.fileExists(atPath: mic.path)
        let env = try mixToM4A(sys: dir.appendingPathComponent("recording.wav"), mic: hasMic ? mic : nil, out: tmp)

        var req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 1800
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        let boundary = "mr-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var fields: [(String, String)] = [("model_id", "scribe_v2"), ("diarize", "true"),
                                          ("timestamps_granularity", "word"), ("tag_audio_events", "false"),
                                          ("no_verbatim", Prefs.verbatim ? "false" : "true")]
        // lingua scelta nelle Impostazioni; per file e link importati (o se automatica) la riconosce ElevenLabs
        if Meeting.at(dir).source != "import", !Prefs.language.isEmpty { fields.append(("language_code", Prefs.language)) }
        fields += Prefs.keyterms.map { ("keyterms", $0) }
        var body = Data()
        for (k, v) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"mix.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(try Data(contentsOf: tmp))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        await LiveTranscriptions.shared.update(path, id: id, phase: .uploading)
        let (data, resp) = try await URLSession.shared.upload(for: req, from: body,
                                                            delegate: TranscriptionUpload(path: path, id: id, bodySize: body.count))
        if let err = apiError(data, resp) { throw TranscriptionError.message(err) }
        struct Word: Decodable { let text: String; let type: String?; let start: Double?; let end: Double?; let speaker_id: String? }
        struct Response: Decodable { let words: [Word] }
        let words = try JSONDecoder().decode(Response.self, from: data).words.filter { $0.type != "audio_event" }
        return format(words.map { ($0.text, $0.type ?? "word", $0.start, $0.end, $0.speaker_id ?? "speaker_0") }, env: env, hasMic: hasMic)
    }

    /// (testo, tipo, inizio, fine, speaker) → markdown con nomi. "Il tuo nome" = la voce più forte nel mic.
    static func format(_ words: [(String, String, Double?, Double?, String)], env: (sys: [Float], mic: [Float]), hasMic: Bool) -> String {
        var energy: [String: (mic: Float, sys: Float)] = [:]
        for (_, type, start, end, sp) in words where type == "word" {
            guard let start, let end else { continue }
            let a = max(0, Int(start * 100)), b = Int(end * 100) + 1
            var e = energy[sp] ?? (0, 0)
            if a < env.mic.count { e.mic += env.mic[a..<min(b, env.mic.count)].reduce(0, +) }
            if a < env.sys.count { e.sys += env.sys[a..<min(b, env.sys.count)].reduce(0, +) }
            energy[sp] = e
        }
        let ratios = energy.mapValues { $0.mic / ($0.sys + 1e-6) }
        let me = hasMic ? ratios.filter { $0.value > 1.5 }.max { $0.value < $1.value }?.key : nil
        var names: [String: String] = [:]
        var others = 0
        for (_, _, _, _, sp) in words where names[sp] == nil {
            if sp == me { names[sp] = Prefs.myName } else { others += 1; names[sp] = String(localized: "Parlante \(others)") }
        }

        var turns: [(Double, String, String)] = []
        for (text, _, start, _, sp) in words {
            let who = names[sp] ?? String(localized: "Parlante \(1)")
            if let last = turns.last, last.1 == who { turns[turns.count - 1].2 += text } else { turns.append((start ?? 0, who, text)) }
        }
        var md = participantsHeader(turns.map(\.1))
        md += turns.compactMap { t, who, text in
            let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : "**[\(stamp(t))] \(who):** \(s)"
        }.joined(separator: "\n\n")
        return md + "\n"
    }

    static func stamp(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// Mixa call + mic in un m4a mono 16 kHz (~20 MB/h) e calcola l'inviluppo (media |x| ogni 10 ms) di ciascuna traccia.
    static func mixToM4A(sys: URL, mic: URL?, out: URL) throws -> (sys: [Float], mic: [Float]) {
        let a = try read16kMono(sys)
        var b = try mic.map(read16kMono) ?? []
        if Prefs.echoReduction, !b.isEmpty { b = EchoGate.clean(mic: b, sys: a).out }
        let n = max(a.count, b.count)
        var mix = [Float](repeating: 0, count: n)
        for i in 0..<a.count { mix[i] += a[i] }
        for i in 0..<b.count { mix[i] += b[i] }

        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000]
        let file = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        var pos = 0
        while pos < n {
            let len = min(16000 * 10, n - pos)
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(len))!
            buf.frameLength = AVAudioFrameCount(len)
            mix.withUnsafeBufferPointer { src in buf.floatChannelData![0].update(from: src.baseAddress! + pos, count: len) }
            try file.write(from: buf)
            pos += len
        }
        return (envelope(a), envelope(b))
    }

    private static func envelope(_ x: [Float]) -> [Float] {
        stride(from: 0, to: x.count, by: 160).map { i in x[i..<min(i + 160, x.count)].reduce(0) { $0 + abs($1) } / 160 }
    }

    static func writeWav(_ samples: [Float], to url: URL) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard !samples.isEmpty, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buf)
    }

    static func read16kMono(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        guard let conv = AVAudioConverter(from: file.processingFormat, to: target) else { throw TranscriptionError.message(String(localized: "Formato audio non supportato")) }
        var out: [Float] = []
        out.reserveCapacity(Int(Double(file.length) * 16000 / file.processingFormat.sampleRate) + 1024)
        let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65536)!
        var done = false
        while true {
            let outBuf = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 65536)!
            var error: NSError?
            let status = conv.convert(to: outBuf, error: &error) { _, st in
                if done { st.pointee = .endOfStream; return nil }
                do { try file.read(into: inBuf) } catch { done = true; st.pointee = .endOfStream; return nil }
                if inBuf.frameLength == 0 { done = true; st.pointee = .endOfStream; return nil }
                st.pointee = .haveData
                return inBuf
            }
            if let error { throw error }
            out.append(contentsOf: UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
            if status == .endOfStream || (status == .inputRanDry && done) || outBuf.frameLength == 0 && done { break }
        }
        return out
    }
}

// MARK: - Modelli per la trascrizione sul Mac

/// Scarica i modelli di Cohere Transcribe 2 (2B o Nano) + diarizzazione con `meeting-transcriber --prepare --model <variante>`.
@MainActor
final class LocalModels: ObservableObject {
    static let shared = LocalModels()

    nonisolated static func readyKey(_ variant: String) -> String { "localModelsReady.v2.\(variant == "nano" ? "nano" : "2b")" }
    nonisolated static func isReady(_ variant: String = Prefs.localModel) -> Bool {
        UserDefaults.standard.bool(forKey: readyKey(variant))
    }

    @Published var ready = LocalModels.isReady()
    @Published var progress: Double?
    @Published var phase = ""
    @Published var error: String?
    private var downloadingVariant: String?

    /// La libreria speech-swift richiede macOS 15
    static var supported: Bool { ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)) }

    /// Chi trascrive sul Mac, o aveva già i modelli della versione precedente (per ripiegare se ElevenLabs non risponde),
    /// riceve i nuovi in background all'avvio: altrimenti la prima trascrizione li scaricherebbe senza mostrare l'avanzamento.
    init() {
        let d = UserDefaults.standard
        refresh(autoDownload: d.string(forKey: "engine") == "local" || d.bool(forKey: "localModelsReady"))
    }

    /// Aggiorna lo stato per la variante scelta (controllando anche la cache locale se il flag non è ancora salvato).
    func select(_ variant: String, autoDownload: Bool = false) {
        let v = variant == "nano" ? "nano" : "2b"
        error = nil
        ready = Self.isReady(v)
        if ready { return }
        refresh(for: v, autoDownload: autoDownload)
    }

    func refresh(for variant: String = Prefs.localModel, autoDownload: Bool = false) {
        let v = variant == "nano" ? "nano" : "2b"
        if Self.isReady(v) {
            if v == Prefs.localModel { ready = true }
            return
        }
        let tool = Transcriber.localTool
        guard Self.supported, FileManager.default.isExecutableFile(atPath: tool) else {
            if v == Prefs.localModel { ready = false }
            return
        }
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["--check", "--model", v]
            let cached = (try? p.run()) != nil && { p.waitUntilExit(); return p.terminationStatus == 0 }()
            await MainActor.run {
                if cached {
                    UserDefaults.standard.set(true, forKey: Self.readyKey(v))
                }
                if v == Prefs.localModel {
                    LocalModels.shared.ready = cached
                    if !cached && autoDownload { LocalModels.shared.download(variant: v) }
                }
            }
        }
    }

    func download(variant: String = Prefs.localModel) {
        guard progress == nil else { return }
        let v = variant == "nano" ? "nano" : "2b"
        downloadingVariant = v
        progress = 0
        phase = ""
        error = nil
        let tool = Transcriber.localTool
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["--prepare", "--model", v]
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            do {
                try p.run()
                for try await line in out.fileHandleForReading.bytes.lines {
                    let parts = line.split(separator: " ", maxSplits: 2)
                    guard parts.count >= 2, parts[0] == "PROGRESS", let pct = Double(parts[1]) else { continue }
                    let phase = parts.count > 2 ? String(parts[2]) : ""
                    await MainActor.run { LocalModels.shared.progress = pct / 100; LocalModels.shared.phase = phase }
                }
                p.waitUntilExit()
                let ok = p.terminationStatus == 0
                let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                await MainActor.run { LocalModels.shared.finish(ok, msg, variant: v) }
            } catch {
                await MainActor.run { LocalModels.shared.finish(false, error.localizedDescription, variant: v) }
            }
        }
    }

    private func finish(_ ok: Bool, _ msg: String, variant: String) {
        progress = nil
        downloadingVariant = nil
        UserDefaults.standard.set(ok, forKey: Self.readyKey(variant))
        ready = Self.isReady()
        if !ok { error = msg.split(separator: "\n").last.map(String.init) ?? String(localized: "download non riuscito") }
    }
}

// MARK: - Riduzione dell'eco

/// Con gli altoparlanti il microfono sente anche la call, e nel transcript alcune frasi degli altri finiscono
/// attribuite a te o compaiono due volte. Avendo la call registrata a parte, dove il microfono sente solo
/// l'eco della call lo silenziamo. Quanta eco arriva al microfono si stima dal meeting stesso: con le cuffie
/// non c'è eco e non cambia niente.
// ponytail: è un "gate" sull'energia, non una vera cancellazione dell'eco: se parli sopra gli altri resta tutto
// (anche l'eco). Upgrade: filtro adattivo NLMS con recording.wav come riferimento.
enum EchoGate {
    static func clean(mic: [Float], sys: [Float]) -> (out: [Float], removed: Double) {
        let hop = 160 // 10 ms a 16 kHz
        let n = mic.count / hop
        guard n > 500, !sys.isEmpty else { return (mic, 0) }
        func envelope(_ x: [Float]) -> [Float] {
            (0..<n).map { i in
                let a = i * hop
                return a < x.count ? x[a..<min(a + hop, x.count)].reduce(0) { $0 + abs($1) } / Float(hop) : 0
            }
        }
        let m = envelope(mic), raw = envelope(sys)
        // l'audio della call arriva al microfono in ritardo (casse → aria → mic): massimo su ±150 ms
        let w = 15
        let s = (0..<n).map { i in raw[max(0, i - w)...min(n - 1, i + w)].max() ?? 0 }

        // eco tipica = mediana del rapporto mic/call quando la call è forte (di solito parlano solo gli altri)
        let loud = max(s.sorted()[n * 4 / 5], 1e-4)
        let ratios = (0..<n).filter { s[$0] >= loud }.map { m[$0] / s[$0] }.sorted()
        guard ratios.count > 100 else { return (mic, 0) }
        let echo = ratios[ratios.count / 2]
        guard echo > 0.05 else { return (mic, 0) } // cuffie: il microfono non sente la call

        var out = mic
        var keepUntil = -1, removed = 0, considered = 0
        for i in 0..<n {
            // la tua voce: molto più forte di quanto l'eco da sola spiegherebbe (200 ms di coda per non mangiare le parole)
            if m[i] > 2.5 * echo * s[i] + 1e-4 { keepUntil = i + 20 }
            if s[i] >= loud { considered += 1 }
            if i > keepUntil {
                for j in i * hop..<(i + 1) * hop { out[j] = 0 }
                removed += 1
            }
        }
        return (out, considered > 0 ? Double(removed) / Double(n) : 0)
    }
}

// MARK: - Export note (Obsidian, Logseq, Notion…)

/// Copia transcript.md in una cartella di note scelta dall'utente (es. un vault Obsidian), con frontmatter.
enum NotesExport {
    static var folder: URL? {
        UserDefaults.standard.string(forKey: "notes.folder").flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
    }
    static var auto: Bool { UserDefaults.standard.object(forKey: "notes.auto") as? Bool ?? true }

    static func exportIfEnabled(_ dir: URL) {
        guard auto, folder != nil else { return }
        _ = try? export(dir)
    }

    /// Scrive (o sovrascrive) la nota del meeting e ne ritorna il percorso
    @discardableResult
    static func export(_ dir: URL) throws -> URL {
        guard let folder else { throw TranscriptionError.message(String(localized: "Scegli la cartella delle note nelle Impostazioni")) }
        let m = Meeting.at(dir)
        let md = try String(contentsOf: dir.appendingPathComponent("transcript.md"), encoding: .utf8)
        let lines = TranscriptLine.parse(md)
        let people = Array(Set(lines.map(\.speaker).filter { !$0.isEmpty })).sorted()
        let date = m.date ?? Date()
        let seconds = (try? AVAudioFile(forReading: dir.appendingPathComponent("recording.wav"))).map { Double($0.length) / $0.fileFormat.sampleRate }
        let label = Prefs.label(m.source)

        func yaml(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        var note = "---\n"
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm" // ora locale, come Obsidian se l'aspetta
        note += "date: \(f.string(from: date))\n"
        note += "source: \(m.source)\n"
        if !label.isEmpty { note += "label: \(yaml(label))\n" }
        note += "participants: [\(people.map(yaml).joined(separator: ", "))]\n"
        if let seconds { note += "duration: \(duration(seconds))\n" }
        note += "tags: [meeting\(label.isEmpty ? "" : ", " + yaml(label.lowercased().replacingOccurrences(of: " ", with: "-")))]\n"
        note += "---\n\n"
        note += "# \(m.app) — \(date.formatted(date: .long, time: .shortened))\n\n"
        if !people.isEmpty { note += String(localized: "**Partecipanti:** \(people.joined(separator: ", "))") + "\n\n" }
        if let summary = try? String(contentsOf: dir.appendingPathComponent("summary.md"), encoding: .utf8) {
            note += summary.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n"
        }
        note += "## Transcript\n\n"
        note += lines.map { $0.speaker.isEmpty ? $0.text : "**[\($0.time)] \($0.speaker):** \($0.text)" }.joined(separator: "\n\n") + "\n"

        f.dateFormat = "yyyy-MM-dd HH.mm"
        let name = "\(f.string(from: date)) \(m.app)"
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent(name + ".md")
        try note.write(to: out, atomically: true, encoding: .utf8)
        try? CloudProvenance.record(out)
        return out
    }
}
