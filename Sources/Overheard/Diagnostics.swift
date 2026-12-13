import AppKit
import AVFoundation
import CryptoKit
import Foundation

/// Un errore con solo dati tecnici: mai audio, trascrizioni, titoli, nomi o percorsi personali.
struct ErrorReport: Codable, Identifiable, Equatable {
    var id: String
    var date: Date
    var kind: String
    /// Uguale per errori uguali (tipo, messaggio normalizzato, versione): chi riceve i report può raggruppare invece di aprire 50 issue.
    var signature: String
    var message: String
    var detail: String
    var app: String
    var os: String
    var hardware: String
    var context: [String: String]
    /// Solo in locale, per ritrovare il report di una riunione. Non viene mai inviato.
    var folder: String?
    var sent: Date?

    /// La copia che può uscire dal Mac.
    var outgoing: ErrorReport { var r = self; r.folder = nil; r.sent = nil; return r }
}

enum ErrorReports {
    static let autoKey = "reports.auto"
    static let maxStored = 50
    static let dailyLimit = 10
    static let resendAfter: TimeInterval = 24 * 3600

    static var directory: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Overheard/Reports", isDirectory: true)
    }

    static var autoSend: Bool { UserDefaults.standard.bool(forKey: autoKey) }

    /// Server che riceve i report (https): UserDefaults "reports.endpoint" oppure la chiave di Info.plist scritta da build.sh.
    static var endpoint: URL? {
        let raw = UserDefaults.standard.string(forKey: "reports.endpoint")
            ?? Bundle.main.object(forInfoDictionaryKey: "OverheardReportEndpoint") as? String ?? ""
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespaces)), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    static let repository = "Til0r/overheard"

    // MARK: costruzione

    /// Toglie da un testo ciò che identifica l'utente: cartella home, nomi delle cartelle delle riunioni, email.
    static func redact(_ text: String, limit: Int = 4000) -> String {
        var s = text
        for home in Set([NSHomeDirectory(), "/Users/\(NSUserName())"]) where home.count > 1 { s = s.replacingOccurrences(of: home, with: "~") }
        s = s.replacingOccurrences(of: #"\d{4}-\d{2}-\d{2}_\d{6}"#, with: "<meeting>", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, with: "<email>", options: .regularExpression)
        return s.count > limit ? "…" + String(s.suffix(limit)) : s
    }

    /// Messaggio senza i pezzi variabili (numeri, percorsi, UUID), per raggruppare errori uguali.
    static func signature(kind: String, message: String, app: String) -> String {
        var m = message.lowercased()
        m = m.replacingOccurrences(of: #"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"#, with: "#", options: .regularExpression)
        m = m.replacingOccurrences(of: #"(/[^\s/]+)+"#, with: "<path>", options: .regularExpression)
        m = m.replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
        let digest = SHA256.hash(data: Data("\(kind)|\(m)|\(app)".utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static func appVersion() -> String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// Dettaglio tecnico di un errore: lo stderr del tool esterno, oppure dominio e codice.
    static func detail(of error: Error) -> String {
        if let e = error as? TranscriptionError, case let .tool(_, stderr) = e { return redact(stderr) }
        let ns = error as NSError
        return redact("\(ns.domain) \(ns.code): \(ns.localizedDescription)\n\(error)")
    }

    static func make(kind: String, message: String, detail: String, context: [String: String], folder: String?) -> ErrorReport {
        let app = appVersion()
        let msg = redact(message, limit: 600)
        return ErrorReport(id: UUID().uuidString, date: Date(), kind: kind, signature: signature(kind: kind, message: msg, app: app),
                           message: msg, detail: detail, app: app, os: ProcessInfo.processInfo.operatingSystemVersionString,
                           hardware: hardwareModel(), context: context, folder: folder, sent: nil)
    }

    /// Formato e durata delle tracce della riunione (nessun contenuto).
    static func audioContext(_ dir: URL) -> [String: String] {
        var out: [String: String] = [:]
        for name in ["recording.wav", "mic.wav"] {
            guard let f = try? AVAudioFile(forReading: dir.appendingPathComponent(name)), f.fileFormat.sampleRate > 0 else { continue }
            let key = name.replacingOccurrences(of: ".wav", with: "")
            out["\(key).seconds"] = String(Int(Double(f.length) / f.fileFormat.sampleRate))
            out["\(key).format"] = "\(Int(f.fileFormat.sampleRate))Hz/\(f.fileFormat.channelCount)ch"
        }
        return out
    }

    // MARK: archivio locale

    private static func url(_ id: String) -> URL { directory.appendingPathComponent("\(id).json") }

    private static let coder: (JSONEncoder, JSONDecoder) = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (e, d)
    }()

    static func save(_ r: ErrorReport) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? coder.0.encode(r).write(to: url(r.id), options: .atomic)
        prune()
    }

    static func all() -> [ErrorReport] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? coder.1.decode(ErrorReport.self, from: $0) }
            .sorted { $0.date > $1.date }
    }

    static func latest(folder: String) -> ErrorReport? { all().first { $0.folder == folder } }

    private static func prune() {
        for r in all().dropFirst(maxStored) { try? FileManager.default.removeItem(at: url(r.id)) }
    }

    /// Registra l'errore di una riunione (sempre in locale) e, se l'utente l'ha scelto, lo invia.
    @discardableResult
    static func record(kind: String, error: Error, folder: URL, engine: String) -> ErrorReport {
        let r = make(kind: kind, message: error.localizedDescription, detail: detail(of: error),
                     context: audioContext(folder).merging(["engine": engine, "echoReduction": String(Prefs.echoReduction)]) { a, _ in a },
                     folder: folder.lastPathComponent)
        save(r)
        if autoSend, endpoint != nil { Task { _ = await send(r, automatic: true) } }
        return r
    }

    /// Il report della riunione fallita; se non c'è (errore di una versione precedente) lo crea dal file transcript.error.
    static func report(forFailedMeeting dir: URL) -> ErrorReport {
        if let r = latest(folder: dir.lastPathComponent) { return r }
        let msg = ((try? String(contentsOf: dir.appendingPathComponent("transcript.error"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let r = make(kind: "transcription", message: msg.isEmpty ? "unknown" : msg, detail: "", context: audioContext(dir), folder: dir.lastPathComponent)
        save(r)
        return r
    }

    // MARK: invio

    /// Quanti invii automatici sono ancora consentiti oggi e se questo errore è già stato mandato di recente.
    static func mayAutoSend(_ r: ErrorReport, defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let log = (defaults.dictionary(forKey: "reports.sentLog") as? [String: Double]) ?? [:]
        let recent = log.filter { now.timeIntervalSince1970 - $0.value < resendAfter }
        if let last = recent[r.signature], now.timeIntervalSince1970 - last < resendAfter { return false }
        return recent.count < dailyLimit
    }

    static func markSent(_ r: ErrorReport, defaults: UserDefaults = .standard, now: Date = Date()) {
        var log = (defaults.dictionary(forKey: "reports.sentLog") as? [String: Double]) ?? [:]
        log = log.filter { now.timeIntervalSince1970 - $0.value < resendAfter }
        log[r.signature] = now.timeIntervalSince1970
        defaults.set(log, forKey: "reports.sentLog")
    }

    @discardableResult
    static func send(_ r: ErrorReport, automatic: Bool) async -> Bool {
        guard let endpoint else { return false }
        if automatic, !mayAutoSend(r) { return false }
        var req = URLRequest(url: endpoint, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(r.signature, forHTTPHeaderField: "X-Overheard-Signature")
        req.httpBody = try? coder.0.encode(r.outgoing)
        guard let (_, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return false }
        markSent(r)
        var sent = r; sent.sent = Date(); save(sent)
        return true
    }

    // MARK: testo e issue

    static func text(_ r: ErrorReport) -> String {
        let r = r.outgoing
        var lines = ["**\(r.kind)** · \(r.message)", "", "- App: \(r.app)", "- macOS: \(r.os)", "- Mac: \(r.hardware)", "- Firma: \(r.signature)"]
        for (k, v) in r.context.sorted(by: { $0.key < $1.key }) { lines.append("- \(k): \(v)") }
        if !r.detail.isEmpty { lines += ["", "```", r.detail, "```"] }
        return lines.joined(separator: "\n")
    }

    /// Issue già compilata: l'utente la rivede e preme "Submit". Il corpo è tagliato perché l'URL resti sotto i limiti dei browser.
    static func issueURL(_ r: ErrorReport) -> URL? {
        var body = text(r)
        if body.count > 5000 { body = String(body.prefix(5000)) + "\n…" }
        var c = URLComponents(string: "https://github.com/\(repository)/issues/new")
        c?.queryItems = [URLQueryItem(name: "title", value: "[\(r.kind)] \(String(r.message.prefix(80)))"),
                         URLQueryItem(name: "body", value: body), URLQueryItem(name: "labels", value: "bug")]
        return c?.url
    }
}

/// "Invia segnalazione…": mostra esattamente cosa uscirebbe dal Mac e lascia scegliere dove mandarlo.
@MainActor
enum ErrorReportPrompt {
    static func present(_ report: ErrorReport) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Segnalazione errore")
        alert.informativeText = String(localized: "Contiene solo dati tecnici: versione, errore e formato dell'audio. Mai audio, trascrizioni, titoli o nomi.")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 220))
        let tv = NSTextView(frame: scroll.bounds)
        tv.string = ErrorReports.text(report)
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        alert.accessoryView = scroll
        alert.addButton(withTitle: String(localized: "Apri su GitHub"))
        alert.addButton(withTitle: String(localized: "Copia"))
        if ErrorReports.endpoint != nil { alert.addButton(withTitle: String(localized: "Invia")) }
        alert.addButton(withTitle: String(localized: "Annulla"))
        let buttons = alert.buttons.map(\.title)
        let hit = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard buttons.indices.contains(hit) else { return }
        switch buttons[hit] {
        case String(localized: "Apri su GitHub"):
            if let url = ErrorReports.issueURL(report) { NSWorkspace.shared.open(url) }
        case String(localized: "Copia"):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ErrorReports.text(report), forType: .string)
        case String(localized: "Invia"):
            Task {
                let ok = await ErrorReports.send(report, automatic: false)
                notify(ok ? String(localized: "Segnalazione inviata") : String(localized: "Invio non riuscito"),
                       ok ? "" : String(localized: "Riprova o usa «Apri su GitHub»."))
            }
        default: break
        }
    }
}
