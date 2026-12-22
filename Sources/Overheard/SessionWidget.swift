// Widget flottante con il riepilogo delle sessioni: stato della registrazione, ultime riunioni, ore registrate oggi e
// questa settimana, cose da fare ancora aperte. Pannello che non ruba il focus alla call; sempre in primo piano
// oppure appoggiato sulla scrivania (menu con il tasto destro sull'icona, overheard://widget).
import AppKit
import AVFoundation
import Combine
import SwiftUI

// MARK: - Dati

/// Fotografia di ~/Meetings per il widget. Nessun accesso a UI o Recorder, così si calcola fuori dal thread principale e si testa.
struct SessionSummary: Equatable, Sendable {
    struct Total: Equatable, Sendable {
        var count = 0
        var seconds = 0.0
    }

    struct Item: Equatable, Sendable {
        let dir: URL
        let line: Int
        let text: String
    }

    var today = Total()
    var week = Total()
    var recent: [URL] = []
    var items: [Item] = [] // le prime, già limitate
    var itemCount = 0 // tutte quelle aperte

    /// Sessioni di oggi e della settimana corrente. Una sessione senza durata nota conta ma non aggiunge ore.
    static func totals(_ sessions: [(date: Date, seconds: Double?)], now: Date, calendar: Calendar = .current) -> (today: Total, week: Total) {
        let week = calendar.dateInterval(of: .weekOfYear, for: now)
        var today = Total(), total = Total()
        for s in sessions {
            guard s.date <= now else { continue }
            if let week, week.contains(s.date) { total.count += 1; total.seconds += s.seconds ?? 0 }
            if calendar.isDate(s.date, inSameDayAs: now) { today.count += 1; today.seconds += s.seconds ?? 0 }
        }
        return (today, total)
    }

    /// Durata di una sessione: header di recording.wav (o mic.wav), altrimenti l'ultimo "[mm:ss]" del transcript.
    /// L'audio può non essere sul Mac (archiviato nel cloud), da qui il ripiego.
    static func seconds(of dir: URL) -> Double? {
        for name in ["recording.wav", "mic.wav"] {
            if let f = try? AVAudioFile(forReading: dir.appendingPathComponent(name)), f.fileFormat.sampleRate > 0, f.length > 0 {
                return Double(f.length) / f.fileFormat.sampleRate
            }
        }
        guard let text = try? String(contentsOf: dir.appendingPathComponent("transcript.md"), encoding: .utf8),
              let stamp = try? NSRegularExpression(pattern: #"\*\*\[(\d+(?::\d{2}){1,2})\]"#),
              let last = stamp.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let range = Range(last.range(at: 1), in: text) else { return nil }
        return text[range].split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
    }

    /// `current`: cartella in registrazione, che non va né mostrata né contata a metà.
    static func load(now: Date = .now, calendar: Calendar = .current, skipping current: String? = nil,
                     recentLimit: Int = 4, itemLimit: Int = 4, itemDays: Int = 30) -> SessionSummary {
        let fm = FileManager.default
        let dirs = Meeting.folders().filter {
            $0.lastPathComponent != current && !fm.fileExists(atPath: $0.appendingPathComponent("recording.tmp.wav").path)
        }
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let itemsSince = calendar.date(byAdding: .day, value: -itemDays, to: now) ?? weekStart
        var summary = SessionSummary()
        summary.recent = Array(dirs.prefix(recentLimit))
        var sessions: [(date: Date, seconds: Double?)] = []
        var open: [Item] = []
        for dir in dirs {
            guard let date = Meeting(url: dir, source: "", title: nil).date else { continue }
            if date < min(weekStart, itemsSince) { break } // ordinate dalla più recente: il resto è più vecchio
            if date >= weekStart { sessions.append((date, seconds(of: dir))) }
            guard date >= itemsSince, let md = try? String(contentsOf: dir.appendingPathComponent("summary.md"), encoding: .utf8) else { continue }
            for l in SummaryLine.parse(md) {
                if case .todo(done: false) = l.kind { open.append(Item(dir: dir, line: l.id, text: l.text)) }
            }
        }
        (summary.today, summary.week) = totals(sessions, now: now, calendar: calendar)
        summary.items = Array(open.prefix(itemLimit))
        summary.itemCount = open.count
        return summary
    }
}

// MARK: - Modello

@MainActor
final class SessionWidgetModel: ObservableObject {
    static let shared = SessionWidgetModel()

    struct Row: Identifiable {
        let meeting: Meeting
        let seconds: Double?
        var id: String { meeting.id }
    }

    struct OpenItem: Identifiable {
        let meeting: Meeting
        let line: Int
        let text: String
        var id: String { "\(meeting.id)#\(line)" }
    }

    @Published private(set) var today = SessionSummary.Total()
    @Published private(set) var week = SessionSummary.Total()
    @Published private(set) var rows: [Row] = []
    @Published private(set) var items: [OpenItem] = []
    @Published private(set) var itemCount = 0

    private var loading = false, dirty = false
    private var subs: [AnyCancellable] = []

    private init() {
        subs.append(NotificationCenter.default.publisher(for: .meetingsChanged).sink { [weak self] _ in self?.reload() })
        // nuova cartella a inizio registrazione, riunione completa a fine: rilegge anche se la trascrizione non è ancora pronta
        subs.append(Recorder.shared.$recording.dropFirst().sink { [weak self] _ in self?.reload() })
    }

    /// Rilegge ~/Meetings fuori dal thread principale. Richieste ravvicinate si fondono in una sola rilettura.
    func reload() {
        guard !loading else { dirty = true; return }
        loading = true
        let current = Recorder.shared.currentDir?.lastPathComponent
        Task.detached {
            let summary = SessionSummary.load(skipping: current)
            let durations = Dictionary(summary.recent.map { ($0, SessionSummary.seconds(of: $0)) }, uniquingKeysWith: { a, _ in a })
            await SessionWidgetModel.shared.finishReload(summary, durations: durations)
        }
    }

    private func finishReload(_ summary: SessionSummary, durations: [URL: Double?]) {
        apply(summary, durations: durations)
        loading = false
        if dirty { dirty = false; reload() }
    }

    private func apply(_ s: SessionSummary, durations: [URL: Double?]) {
        today = s.today
        week = s.week
        rows = s.recent.map { Row(meeting: Meeting.at($0), seconds: durations[$0] ?? nil) }
        var byDir: [URL: Meeting] = [:]
        items = s.items.map { item in
            let meeting = byDir[item.dir] ?? Meeting.at(item.dir)
            byDir[item.dir] = meeting
            return OpenItem(meeting: meeting, line: item.line, text: item.text)
        }
        itemCount = s.itemCount
    }

    func complete(_ item: OpenItem) {
        // se il riassunto è stato rigenerato la riga non è più una cosa da fare: la rilettura toglie l'elemento dall'elenco
        _ = try? SummaryLine.setDone(in: item.meeting.url, line: item.line, done: true)
        NotificationCenter.default.post(name: .meetingsChanged, object: nil)
    }
}

// MARK: - Sezioni (ordine e visibilità, regolabili dalle Impostazioni)

@MainActor
final class WidgetLayout: ObservableObject {
    static let shared = WidgetLayout()
    private static let orderKey = "sessionWidget.order", hiddenKey = "sessionWidget.hidden"

    enum Section: String, CaseIterable, Identifiable {
        case stats, recent, actions
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .stats: "Statistiche"
            case .recent: "Ultime riunioni"
            case .actions: "Azioni aperte"
            }
        }
    }

    struct Entry: Identifiable, Equatable {
        let section: Section
        var enabled = true
        var id: String { section.rawValue }
    }

    @Published private(set) var entries: [Entry]
    var visible: [Section] { entries.filter(\.enabled).map(\.section) }

    private init() {
        let d = UserDefaults.standard
        entries = Self.decode(order: d.string(forKey: Self.orderKey) ?? "", hidden: d.string(forKey: Self.hiddenKey) ?? "")
    }

    /// Ordine e nascoste salvati come liste separate da virgole. Voci sconosciute si ignorano, quelle nuove si aggiungono in coda.
    nonisolated static func decode(order: String, hidden: String) -> [Entry] {
        var seen = Set<Section>()
        let known = order.split(separator: ",").compactMap { Section(rawValue: String($0)) }.filter { seen.insert($0).inserted }
        let hide = Set(hidden.split(separator: ",").map(String.init))
        return (known + Section.allCases.filter { !seen.contains($0) }).map { Entry(section: $0, enabled: !hide.contains($0.rawValue)) }
    }

    func setEnabled(_ section: Section, _ on: Bool) {
        guard let i = entries.firstIndex(where: { $0.section == section }) else { return }
        entries[i].enabled = on
        save()
    }

    func move(_ section: Section, by offset: Int) {
        guard let i = entries.firstIndex(where: { $0.section == section }), entries.indices.contains(i + offset) else { return }
        entries.swapAt(i, i + offset)
        save()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(entries.map(\.section.rawValue).joined(separator: ","), forKey: Self.orderKey)
        d.set(entries.filter { !$0.enabled }.map(\.section.rawValue).joined(separator: ","), forKey: Self.hiddenKey)
    }
}

// MARK: - Vista

/// Trascina la finestra dalle zone senza controlli. Le viste SwiftUI in un NSHostingView non lasciano partire il
/// trascinamento di sistema, quindi lo si avvia a mano. performDrag segue il mouse finché non lo si rilascia.
private let windowDrag = DragGesture(minimumDistance: 2).onChanged { _ in
    guard NSEvent.pressedMouseButtons & 1 != 0, let event = NSApp.currentEvent, let window = event.window else { return }
    window.performDrag(with: event)
}

struct SessionWidgetView: View {
    @ObservedObject var rec = Recorder.shared
    @ObservedObject var model = SessionWidgetModel.shared
    @ObservedObject var layout = WidgetLayout.shared
    @AppStorage(WidgetController.onTopKey) private var onTop = true

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(layout.visible) { section in
                        switch section {
                        case .stats: stats
                        case .recent: if !model.rows.isEmpty { recent }
                        case .actions: actions
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 88) // spazio per il pulsante di registrazione
            }
            .scrollIndicators(.never)
        }
        .frame(minWidth: WidgetController.minSize.width, maxWidth: .infinity, minHeight: WidgetController.minSize.height, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottomTrailing) { fab.padding(18) }
        .foregroundStyle(.white)
        .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black).gesture(windowDrag) }
        .environment(\.colorScheme, .dark)
        .onAppear { model.reload() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            LogoView(recording: rec.recording, size: 22, paused: !rec.recording)
            Group {
                if rec.busy {
                    Text(rec.recording ? "Salvataggio…" : "Avvio…")
                } else if rec.recording {
                    Text(sourceLabel(rec.source).0).foregroundStyle(sourceLabel(rec.source).1) // il tempo sta accanto al pulsante
                } else {
                    Text("Widget riepilogo")
                }
            }
            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Button { WidgetController.shared.onTop.toggle() } label: {
                Image(systemName: onTop ? "pin.fill" : "pin.slash")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.6))
            .help(onTop ? String(localized: "Sempre in primo piano") : String(localized: "Sulla scrivania"))
            Button { WidgetController.shared.hide() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .help("Chiudi")
        }
        .font(.system(size: 12, weight: .semibold))
        .contentShape(Rectangle())
        .gesture(windowDrag)
    }

    /// Pulsante flottante: avvia e ferma la registrazione; durante la registrazione ha accanto il tempo trascorso
    private var fab: some View {
        HStack(spacing: 12) {
            if rec.recording, !rec.busy, let since = rec.since {
                Text(since, style: .timer) // si aggiorna da solo, nessun timer da tenere acceso a riposo
                    .monospacedDigit()
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.white.opacity(0.1), in: Capsule())
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            fabButton
        }
        .animation(.easeOut(duration: 0.2), value: rec.recording)
    }

    private var fabButton: some View {
        Button { rec.toggle() } label: {
            ZStack {
                Circle().fill(rec.recording ? Color.red : Color.white)
                Image(systemName: rec.recording ? "stop.fill" : "record.circle")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(rec.recording ? .white : .black)
                    .symbolEffect(.pulse, isActive: rec.recording)
            }
            .frame(width: 58, height: 58)
            .shadow(color: rec.recording ? .red.opacity(0.6) : .white.opacity(0.15), radius: 14, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(rec.busy)
    }

    private var stats: some View {
        HStack(spacing: 8) {
            stat("Oggi", model.today)
            stat("Settimana", model.week)
        }
    }

    private func stat(_ title: LocalizedStringKey, _ total: SessionSummary.Total) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
            Text("\(total.count)").font(.system(size: 22, weight: .bold, design: .rounded))
            Text(total.seconds > 0 ? duration(total.seconds) : "–").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Ultime riunioni").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
                Spacer()
                Button("Vedi tutte") { TranscriptWindow.show(nil) }
                    .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
            ForEach(model.rows) { row in
                Button { TranscriptWindow.show(row.meeting) } label: {
                    HStack(spacing: 8) {
                        SourceIcon(source: row.meeting.source)
                        Text(row.meeting.app).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(row.seconds.map { "\(row.meeting.when) · \(duration($0))" } ?? row.meeting.when)
                            .foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Azioni aperte").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
            if model.items.isEmpty {
                Text("Nessuna azione aperta").font(.callout).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(model.items) { item in
                HStack(alignment: .top, spacing: 8) {
                    Button { model.complete(item) } label: { Image(systemName: "circle") }
                        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6))
                    Button { TranscriptWindow.show(item.meeting) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.text).lineLimit(2).multilineTextAlignment(.leading)
                            Text("\(item.meeting.app) · \(item.meeting.when)").font(.caption2).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .font(.callout)
            }
            if model.itemCount > model.items.count {
                Text("+\(model.itemCount - model.items.count) altre").font(.caption).foregroundStyle(.white.opacity(0.5))
            }
        }
    }
}

// MARK: - Finestra

@MainActor
final class WidgetController: ObservableObject {
    static let shared = WidgetController()
    nonisolated static let minSize = NSSize(width: 260, height: 200)
    nonisolated static let defaultSize = NSSize(width: 340, height: 460)
    nonisolated static let onTopKey = "sessionWidget.onTop"
    private static let visibleKey = "sessionWidget.visible"

    private var panel: Panel?

    @Published private(set) var isVisible = false

    /// true = sempre in primo piano; false = appoggiato sulla scrivania, sotto le finestre
    @Published var onTop = UserDefaults.standard.object(forKey: WidgetController.onTopKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(onTop, forKey: Self.onTopKey); applyMode() }
    }

    /// All'avvio riapre il widget se era aperto alla chiusura
    func setup() {
        if UserDefaults.standard.bool(forKey: Self.visibleKey) { show() }
    }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        let panel = self.panel ?? makePanel()
        applyMode()
        panel.orderFrontRegardless()
        isVisible = true
        UserDefaults.standard.set(true, forKey: Self.visibleKey)
    }

    func hide() {
        panel?.orderOut(nil)
        isVisible = false
        UserDefaults.standard.set(false, forKey: Self.visibleKey)
    }

    private func makePanel() -> Panel {
        let host = NSHostingView(rootView: SessionWidgetView())
        host.sizingOptions = [] // la dimensione la sceglie l'utente trascinando i bordi, non il contenuto
        let panel = Panel(contentRect: NSRect(origin: .zero, size: Self.defaultSize), styleMask: [.borderless, .nonactivatingPanel, .resizable],
                          backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.minSize = Self.minSize
        panel.contentView = host
        // posizione e dimensione scelte dall'utente; la prima volta in alto a destra
        if !panel.setFrameUsingName("SessionWidget"), let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - Self.defaultSize.width - 24, y: screen.maxY - Self.defaultSize.height - 24))
        }
        panel.setFrameAutosaveName("SessionWidget")
        self.panel = panel
        return panel
    }

    private func applyMode() {
        guard let panel else { return }
        if onTop {
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1) // sopra le icone, sotto ogni finestra
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        }
    }
}
