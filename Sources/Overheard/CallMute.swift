// "Se sono in muto, sono in muto": macOS non dice se un'altra app ti ha messo in muto, quindi si legge
// il pulsante del microfono nell'app della call tramite Accessibilità.
// ponytail: si riconoscono le etichette (italiano e inglese). Se l'app è in un'altra lingua o non espone
// il pulsante, lo stato resta sconosciuto e si registra. Upgrade: altre etichette in `muted`/`live`.
import AppKit
import ApplicationServices

enum MicStatus: Equatable { case noCall, open, muted, unknown }

enum CallMute {
    // L'etichetta dice l'azione: "Riattiva" si vede quando sei in muto.
    private static let muted: Set<String> = ["turn on microphone", "turn on mic", "unmute mic", "unmute microphone", "attiva microfono",
                                             "attiva il microfono", "riattiva microfono", "riattiva il microfono"]
    private static let live: Set<String> = ["turn off microphone", "turn off mic", "mute mic", "mute microphone", "disattiva microfono",
                                            "disattiva il microfono"]
    // Senza la parola "microfono" valgono solo in Webex, Zoom e Teams: nel browser sono
    // il volume di un video, nelle chat le notifiche silenziate.
    private static let mutedInApp: Set<String> = ["unmute", "unmute audio", "unmute my audio", "riattiva audio", "riattiva l'audio"]
    private static let liveInApp: Set<String> = ["mute", "mute audio", "mute my audio", "disattiva audio", "disattiva l'audio"]

    /// true = in muto, false = microfono aperto, nil = non si capisce (nessun pulsante, o pulsanti discordi).
    static func state(labels: [String], source: String) -> Bool? {
        let generic = ["webex", "zoom", "teams"].contains(source)
        var found = Set<Bool>()
        for raw in labels {
            // via la scorciatoia: "Turn off microphone (⌘ + d)", "Mute, button"
            // WhatsApp mette segni invisibili (U+200E) davanti alle etichette
            let clean = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.properties.generalCategory != .format }))
            let label = clean.prefix { $0 != "(" && $0 != "," }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "’", with: "'")
            if muted.contains(label) || (generic && mutedInApp.contains(label)) { found.insert(true) }
            if live.contains(label) || (generic && liveInApp.contains(label)) { found.insert(false) }
        }
        return found.count == 1 ? found.first : nil
    }

    static var allowed: Bool { AXIsProcessTrusted() }

    /// Mostra la richiesta di macOS per il permesso Accessibilità, se manca.
    static func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}

/// Controlla ogni secondo, finché si registra, se sei in muto. `onChange` arriva su una coda sua.
final class CallMuteMonitor {
    private struct App {
        let source: String
        var buttons: [AXUIElement] = [] // trovati all'ultima scansione: rileggerli costa poco
        var nextScan = Date.distantPast
        var failures = 0
    }

    private let queue = DispatchQueue(label: "call-mute", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var status = MicStatus.noCall
    private var apps: [pid_t: App] = [:] // le app di call viste in questa registrazione
    private var log: (String) -> Void = { _ in }

    func start(log: @escaping (String) -> Void, _ onChange: @escaping (MicStatus) -> Void) {
        self.log = log
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = self.poll()
            guard now != self.status else { return }
            self.status = now
            self.log("muto: \(now), pulsanti \(self.apps.values.flatMap { $0.buttons.flatMap(Self.labels) })")
            onChange(now)
        }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func poll() -> MicStatus {
        let active = Self.callApps()
        for (pid, source) in active where apps[pid] == nil { apps[pid] = App(source: source) }
        guard CallMute.allowed else { return apps.isEmpty ? .noCall : .unknown }
        var states = Set<Bool>()
        for pid in Array(apps.keys) {
            let state = state(of: pid)
            if let state { states.insert(state) }
            // in muto un'app può smettere di usare l'audio: si dimentica solo se è chiusa o sparisce anche il pulsante
            else if active[pid] == nil, NSRunningApplication(processIdentifier: pid) == nil || apps[pid]?.failures ?? 0 >= 3 {
                apps[pid] = nil
            }
        }
        if apps.isEmpty { return .noCall }
        if states.count == 1 { return states.first! ? .muted : .open }
        // non leggibile (finestra ridotta, scheda in secondo piano): se eri in muto ci resti
        return status == .muted ? .muted : .unknown
    }

    private static func callApps() -> [pid_t: String] {
        let ids = Set(audioUsers(input: true, output: false) + audioUsers(input: false, output: true))
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }
        var out: [pid_t: String] = [:]
        for id in ids.map({ $0.lowercased() }) {
            // l'audio spesso è di un processo di servizio (com.google.Chrome.helper, WebKit)
            let owner = id.hasPrefix("com.apple.webkit") ? "com.apple.safari" : id.contains("avconferenced") ? "com.apple.facetime" : id
            guard let source = meetingSource(bundleIDs: [owner], duplexBundleIDs: [owner]) else { continue }
            for app in running {
                guard let b = app.bundleIdentifier?.lowercased(), owner == b || owner.hasPrefix(b + ".") else { continue }
                out[app.processIdentifier] = source
            }
        }
        return out
    }

    private func state(of pid: pid_t) -> Bool? {
        guard var app = apps[pid] else { return nil }
        defer { apps[pid] = app }
        if let s = CallMute.state(labels: app.buttons.flatMap(Self.labels), source: app.source) {
            app.failures = 0
            return s
        }
        // scorrere tutta la finestra costa: se il pulsante non c'è, si riprova sempre più di rado
        guard Date() >= app.nextScan else { return nil }
        app.buttons = Self.scan(pid, source: app.source)
        let s = CallMute.state(labels: app.buttons.flatMap(Self.labels), source: app.source)
        app.failures = s == nil ? app.failures + 1 : 0
        app.nextScan = Date().addingTimeInterval(min(10, 3 * Double(app.failures)))
        return s
    }

    private static func scan(_ pid: pid_t, source: String) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        // Chrome e le app Electron costruiscono l'albero di accessibilità solo se qualcuno lo chiede
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if source == "meet" { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        var queue = [app], next = 0, found: [AXUIElement] = []
        let deadline = Date().addingTimeInterval(2)
        while next < queue.count, next < 20000, Date() < deadline {
            let element = queue[next]
            next += 1
            let role = value(element, kAXRoleAttribute) as? String ?? ""
            if [kAXButtonRole, kAXCheckBoxRole, kAXMenuItemRole].contains(role),
               value(element, kAXEnabledAttribute) as? Bool != false,
               CallMute.state(labels: labels(element), source: source) != nil { found.append(element) }
            queue += value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        return found
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &v) == .success ? v : nil
    }

    private static func labels(_ element: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty }
    }
}
