import AppKit
import ServiceManagement

enum BackgroundCallMode: String, CaseIterable {
    case off, notify, record

    static let key = "backgroundCalls.mode"
    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .off
    }

    var title: String {
        switch self {
        case .off: String(localized: "Disattivato")
        case .notify: String(localized: "Mostra una notifica")
        case .record: String(localized: "Registra automaticamente")
        }
    }
}

enum BackgroundCalls {
    static let service = SMAppService.agent(plistName: "com.anonbeat.overheard.calls.plist")
    static let agentArgument = "--watch-calls"
    static let launchArgument = "--detected-call"
    static let lastBundleIDKey = "backgroundCalls.lastBundleID"
    static let lastDetectionKey = "backgroundCalls.lastDetection"

    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path)
    }

    static func hasCallAudio(_ bundleID: String, inputBundleIDs: [String] = micUsers()) -> Bool {
        inputBundleIDs.contains { $0.lowercased() == bundleID }
            || audioUsers(input: false, output: true).contains { $0.lowercased() == bundleID }
    }

    static func conferenceSource(_ url: URL) -> String? {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return nil }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") { return "zoom" }
        if host == "webex.com" || host.hasSuffix(".webex.com") { return "webex" }
        return nil
    }

    static func calendarCallBundleID(_ outputBundleIDs: [String], conferenceSources: Set<String>) -> String? {
        outputBundleIDs.map { $0.lowercased() }.sorted().first { bundleID in
            desktopMeetingSources(bundleIDs: [bundleID]).contains(where: conferenceSources.contains)
        }
    }

    static func callBundleID(_ duplexBundleIDs: [String], ownBundleID: String?) -> String? {
        let ownID = ownBundleID?.lowercased()
        return duplexBundleIDs.map { $0.lowercased() }.filter {
            !$0.isEmpty && $0 != "com.apple.replayd" && $0 != ownID
        }.min()
    }

    private static func mutedCallBundleID() -> String? {
        let output = audioUsers(input: false, output: true)
        guard !desktopMeetingSources(bundleIDs: output).isEmpty else { return nil }
        return calendarCallBundleID(output, conferenceSources: MeetingCalendar.currentConferenceSources())
    }

    static func runAgent() {
        let watcher = CallWatcher()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in watcher.poll() }
        RunLoop.main.run()
    }

    private final class CallWatcher: @unchecked Sendable {
        // Accessed only by the timer on the main run loop.
        private var state = BackgroundCallDetection()

        func poll() {
            guard BackgroundCallMode.current != .off, let bundleID = Bundle.main.bundleIdentifier else { return }
            let source = callBundleID(micUsers(duplex: true), ownBundleID: bundleID)
                ?? mutedCallBundleID()
            let appIsOpen = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
            guard let source = state.launchSource(source, appIsOpen: appIsOpen) else { return }
            UserDefaults.standard.set(source, forKey: lastBundleIDKey)
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: lastDetectionKey)

            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.arguments = [launchArgument, source]
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        }
    }
}


// Confirm two samples before launching or rearming after a brief audio interruption.
struct BackgroundCallDetection {
    private var lastSource: String?
    private var consecutiveSamples = 0
    private var handledSource: String?

    mutating func launchSource(_ source: String?, appIsOpen: Bool) -> String? {
        consecutiveSamples = source == lastSource ? min(consecutiveSamples + 1, 2) : 1
        lastSource = source
        if let source, appIsOpen { handledSource = source }
        guard consecutiveSamples == 2 else { return nil }
        guard let source else {
            handledSource = nil
            return nil
        }
        guard source != handledSource else { return nil }
        handledSource = source
        return source
    }
}
