import AppKit
import EventKit
import SwiftUI
import UniformTypeIdentifiers

// Keep calendar objects on the reading thread. Only totals reach the UI and the PNG.
struct WrappedStats: Equatable, Sendable {
    struct Booking {
        let start: Date
        let end: Date
        var allDay = false
        var free = false
        var cancelled = false
        var declined = false
    }

    var count = 0
    var seconds: TimeInterval = 0
    var longest: TimeInterval = 0
    var weekdays = Array(repeating: 0, count: 7)

    var peak: Int? {
        guard count > 0 else { return nil }
        return weekdays.firstIndex(of: weekdays.max()!)
    }

    static var locale: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "it")
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.locale = locale
        return calendar
    }

    static func interval(year: Int, now: Date, calendar: Calendar) -> DateInterval? {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: start),
              start < now else { return nil }
        return DateInterval(start: start, end: min(end, now))
    }

    mutating func add(_ booking: Booking, in range: DateInterval, calendar: Calendar) {
        guard !booking.allDay, !booking.free, !booking.cancelled, !booking.declined,
              booking.start >= range.start, booking.start < range.end else { return }
        let duration = min(booking.end, range.end).timeIntervalSince(booking.start)
        guard duration > 0 else { return }
        count += 1
        seconds += duration
        longest = max(longest, duration)
        weekdays[calendar.component(.weekday, from: booking.start) - 1] += 1
    }

    static func read(year: Int) -> WrappedStats {
        var stats = WrappedStats()
        let calendar = Self.calendar
        guard MeetingCalendar.authorized,
              let range = interval(year: year, now: Date(), calendar: calendar) else { return stats }
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        store.enumerateEvents(matching: predicate) { event, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard let start = event.startDate, let end = event.endDate else { return }
            stats.add(Booking(start: start, end: end, allDay: event.isAllDay,
                              free: event.availability == .free, cancelled: event.status == .canceled,
                              declined: event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true),
                      in: range, calendar: calendar)
        }
        return stats
    }
}

@MainActor
enum WrappedWindow {
    private static var window: NSWindow?

    static func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 710),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Meeting Wrapped"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = .black
            w.collectionBehavior = [.fullScreenPrimary]
            w.contentMinSize = NSSize(width: 720, height: 520)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: WrappedView())
            w.center()
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
                w.setFrame(screen.visibleFrame.insetBy(dx: 30, dy: 30), display: false)
            }
            window = w
            w.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { if w.isVisible { w.toggleFullScreen(nil) } }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    static func close() { window?.close() }

    static func didClose(_ sender: Any?) {
        guard let w = sender as? NSWindow, w === window else { return }
        window = nil
    }
}

extension WrappedStats {
    func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes == 0 { return "<1 min" }
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)
            .locale(Self.locale))
    }

    var workdays: String { (seconds / 28800).formatted(.number.precision(.fractionLength(1))) }
    var weekday: String { peak.map { Self.calendar.weekdaySymbols[$0] } ?? "–" }
}

// Whole plays only. The film and naps use the total. The song uses the longest event.
enum WrappedJoke: String, CaseIterable {
    case movie, nap, song, speed, horror

    var icon: String {
        switch self {
        case .movie: "film"
        case .nap: "moon.zzz.fill"
        case .song: "music.note"
        case .speed: "bolt.fill"
        case .horror: "theatermasks.fill"
        }
    }

    var title: String {
        switch self {
        case .movie: String(localized: "Ricomincio da capo")
        case .nap: String(localized: "Pisolini da 20 minuti")
        case .song: "Bohemian Rhapsody"
        case .speed: String(localized: "Impegno più lungo")
        case .horror: String(localized: "Impegni in calendario")
        }
    }

    var line: String {
        switch self {
        case .movie: String(localized: "Stesso giorno, stessa riunione. Almeno nel film cambia il finale.")
        case .nap: String(localized: "Potevo svegliarmi riposato. Ho scelto «Accetta tutti».")
        case .song: String(localized: "I Queen ci hanno messo meno a cambiare genere che noi a condividere lo schermo.")
        case .speed: String(localized: "Durata da record. Non ho fatto in tempo a dire «Mi sentite?».")
        case .horror: String(localized: "Il mio calendario ha un genere preferito. L’horror.")
        }
    }

    func plays(_ stats: WrappedStats) -> Int {
        switch self {
        case .movie: Int(stats.seconds / 6060)
        case .nap: Int(stats.seconds / 1200)
        case .song: Int(stats.longest / 355)
        case .speed, .horror: 0
        }
    }

    func heading(_ stats: WrappedStats) -> String {
        let n = plays(stats)
        switch self {
        case .speed: return stats.duration(stats.longest)
        case .horror: return stats.count.formatted() + " · " + title
        default: return title + " × " + n.formatted()
        }
    }
}

extension WrappedStats {
    // Numeric, versioned snapshot read by docs/wrapped/share.js. Never include event metadata.
    func shareURL(year: Int, variant: Int) -> URL? {
        guard count > 0, weekdays.count == 7, weekdays.reduce(0,+) == count,
              longest > 0, variant >= 0 else { return nil }
        let joke = jokes[variant % jokes.count]
        let numbers = [year, count, Int((seconds * 1000).rounded()), Int((longest * 1000).rounded())] + weekdays
        let payload = numbers.map(String.init).joined(separator: ".")
        return URL(string: "https://getoverheard.dev/wrapped/#v1.c.\(joke.rawValue).\(payload)")
    }

    // Stable art IDs keep the export and navigation independent of optional slides.
    var sceneIDs: [Int] {
        var ids = [0, 1]
        if jokes.contains(.movie) { ids.append(5) }
        ids.append(2)
        if jokes.contains(.nap) { ids.append(6) }
        ids.append(3)
        if jokes.contains(.song) { ids.append(7) }
        return ids + [4]
    }

    var jokes: [WrappedJoke] {
        WrappedJoke.allCases.filter {
            switch $0 {
            case .speed: WrappedJoke.song.plays(self) == 0
            case .horror: true
            default: $0.plays(self) > 0
            }
        }
    }
}

// The share image is rendered independently of window size and playback position.
struct WrappedPoster: View {
    let stats: WrappedStats
    let year: Int
    var variant = 0
    var body: some View {
        let joke = stats.jokes[variant % stats.jokes.count]
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: "Meeting Wrapped").font(.title2.bold())
                Spacer()
                Text(verbatim: String(year)).font(.title3.bold()).foregroundStyle(WrappedPalette.peach)
            }
            Spacer()
            Text("Tempo in calendario").font(.headline).foregroundStyle(.white.opacity(0.7))
            Text(verbatim: stats.duration(stats.seconds))
                .frame(maxWidth: 240, alignment: .leading)
                .font(.system(size: 66, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.35)
                .foregroundStyle(WrappedPalette.flame)
            VStack(alignment: .leading, spacing: 4) {
                if joke == .song {
                    Text("Nell’impegno più lungo").font(.caption.bold()).foregroundStyle(.white.opacity(0.8))
                }
                Label(joke.heading(stats), systemImage: joke.icon)
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                    .foregroundStyle(WrappedPalette.peach).lineLimit(1).minimumScaleFactor(0.55)
                Text(verbatim: joke.line).font(.system(size: 15, weight: .semibold))
                    .lineLimit(3).minimumScaleFactor(0.75).layoutPriority(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 28) {
                WrappedWeek(stats: stats).frame(width: 165, height: 104)
                VStack(alignment: .leading, spacing: 4) {
                    row("Impegni in calendario", stats.count.formatted())
                    row("Impegno più lungo", stats.duration(stats.longest))
                    row("Giorno più intenso", stats.weekday)
                }
            }
            Spacer()
            Text(verbatim: "Overheard  /  getoverheard.dev").font(.callout.bold())
        }
        .padding(28).frame(width: 432, height: 432, alignment: .leading)
        .foregroundStyle(.white)
        .background(alignment: .topTrailing) {
            WrappedArt(page: 0).frame(width: 119, height: 119).offset(x: 2, y: 45)
        }
        .background(RadialGradient(colors: [WrappedPalette.coral.opacity(0.32), .black], center: .topTrailing, startRadius: 0, endRadius: 395))
        .background(.black).clipped()
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).opacity(0.72)
            Text(verbatim: value).font(.title3.bold())
        }.lineLimit(1).minimumScaleFactor(0.62)
    }
}

struct WrappedScene: View {
    let stats: WrappedStats
    let year: Int
    let index: Int
    let active: Bool
    var motion = true
    var variant = 0
    var nextJoke: () -> Void = {}
    @State private var copiedLink: URL?
    @State private var showDisclosure = false

    private var accent: Color { WrappedPalette.accent(index) }
    private var bonus: WrappedJoke? {
        switch index {
        case 5: .movie
        case 6: .nap
        case 7: .song
        default: nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            let unit = min(geo.size.width / 1200, geo.size.height / 760)
            let side = min(geo.size.width * 0.46, geo.size.height * 0.68)
            HStack(spacing: 0) {
                copy(unit)
                    .frame(width: geo.size.width * 0.42, alignment: .leading)
                Spacer(minLength: 0)
                artwork(side: side)
                    .frame(width: side, height: side)
            }
            .padding(.horizontal, geo.size.width * 0.065)
            .frame(width: geo.size.width, height: geo.size.height)
            .background(RadialGradient(colors: [accent.opacity(0.29), accent.opacity(0.08), .black],
                                       center: UnitPoint(x: 0.72, y: 0.48), startRadius: 0, endRadius: side * 0.92))
            .background(.black)
            .foregroundStyle(.white)
        }
    }

    @ViewBuilder private func artwork(side: CGFloat) -> some View {
        if index == 4 {
            WrappedPoster(stats: stats, year: year, variant: variant)
                .scaleEffect(side * 0.9 / 432)
                .frame(width: side * 0.9, height: side * 0.9)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.055))
                .overlay(RoundedRectangle(cornerRadius: side * 0.055).stroke(.white.opacity(0.16)))
                .shadow(color: .black.opacity(0.6), radius: 32, y: 18)
        } else if index == 2 {
            WrappedWeek(stats: stats).frame(width: side * 0.86, height: side * 0.72)
        } else if motion && active {
            TimelineView(.animation(minimumInterval: 1/24)) { time in
                WrappedArt(page: index, phase: time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 900) * .pi / 18)
            }
        } else {
            WrappedArt(page: index)
        }
    }

    @ViewBuilder private func copy(_ unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 18 * unit) {
            if index == 0 || index == 4 {
                Text(verbatim: String(year)).font(.system(size: 34 * unit, weight: .bold, design: .rounded))
                    .foregroundStyle(WrappedPalette.peach)
                VStack(alignment: .leading, spacing: -14 * unit) {
                    Text(verbatim: "Meeting")
                    Text(verbatim: "Wrapped").foregroundStyle(WrappedPalette.flame)
                }
                .font(.system(size: 103 * unit, weight: .black, design: .rounded)).tracking(-5 * unit)
                .lineLimit(1).minimumScaleFactor(0.65)
            } else if let bonus {
                if bonus == .song {
                    Text("Nell’impegno più lungo").foregroundStyle(.white.opacity(0.75))
                        .font(.system(size: max(14, 20 * unit), weight: .semibold))
                }
                Text(verbatim: bonus.title).font(.system(size: 44 * unit, weight: .bold, design: .rounded))
                Text(verbatim: bonus.plays(stats).formatted() + "×")
                    .font(.system(size: 140 * unit, weight: .black, design: .rounded))
                    .tracking(-5 * unit).lineLimit(1).minimumScaleFactor(0.32)
                    .foregroundStyle(LinearGradient(colors: [.white, accent], startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                let title: LocalizedStringKey = index == 1 ? "Tempo in calendario" : index == 2 ? "Impegni in calendario" : "Impegno più lungo"
                Text(title).font(.system(size: 34 * unit, weight: .semibold, design: .rounded))
                let value = index == 1 ? stats.duration(stats.seconds) : index == 2 ? stats.count.formatted() : stats.duration(stats.longest)
                Text(verbatim: value).font(.system(size: 140 * unit, weight: .black, design: .rounded))
                    .tracking(-5 * unit).lineLimit(1).minimumScaleFactor(0.28)
                    .foregroundStyle(LinearGradient(colors: [.white, accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .contentTransition(.numericText())
            }
            Group {
                switch index {
                case 0: Text("Scorri per ripercorrere il tuo anno.")
                case 1:
                    metric("Giornate da 8 ore", stats.workdays)
                    if !stats.jokes.contains(.movie) { Text(verbatim: WrappedJoke.horror.line) }
                case 2:
                    metric("Giorno più intenso", stats.weekday)

                case 3:
                    metric("Quota del tempo totale", (stats.longest / max(stats.seconds, 1)).formatted(.percent.precision(.fractionLength(1))))
                    if !stats.jokes.contains(.song) { Text(verbatim: WrappedJoke.speed.line) }
                case 5...7:
                    if let bonus { Text(verbatim: bonus.line).foregroundStyle(.white) }
                default:
                    Button(action: nextJoke) {
                        Label("Cambia battuta", systemImage: "shuffle").font(.headline)
                            .padding(.horizontal, 18).padding(.vertical, 11)
                            .background(.white.opacity(0.12), in: Capsule())
                    }.buttonStyle(.plain).foregroundStyle(.white)
                    if let link = stats.shareURL(year: year, variant: variant) {
                        Button { showDisclosure = true } label: {
                            Label(copiedLink == link ? "Link copiato" : "Copia link",
                                  systemImage: copiedLink == link ? "checkmark" : "link")
                                .font(.headline).padding(.horizontal, 18).padding(.vertical, 11)
                                .background(.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain).foregroundStyle(.white)
                        .alert("Copia link", isPresented: $showDisclosure, presenting: link) { url in
                            Button("Annulla", role: .cancel) {}
                            Button("Copia") {
                                let board = NSPasteboard.general
                                board.clearContents()
                                copiedLink = board.setString(url.absoluteString, forType: .string) ? url : nil
                            }
                        } message: { _ in
                            Text("Chi ha il link vede anno, origine, totali, durata massima, conteggi per giorno della settimana e battuta. Nessun nome, data degli eventi o testo. Il link non scade e non si può revocare.")
                        }
                    }
                    Text("Tempo pianificato, non presenza effettiva. Include blocchi personali e impegni sovrapposti.")
                }
            }
            .font(.system(size: max(15, 21 * unit), weight: .medium))
            .foregroundStyle(.white.opacity(0.72)).lineSpacing(4 * unit)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metric(_ key: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(key)
            Text(verbatim: value).font(.title.bold()).foregroundStyle(.white)
        }
    }
}

private struct WrappedView: View {
    @State private var year = WrappedStats.calendar.component(.year, from: Date())
    @State private var variant = 0
    @State private var position: Int? = 0
    @State private var stats: WrappedStats?
    @State private var access = EKEventStore.authorizationStatus(for: .event)
    @State private var refresh = 0
    @State private var error = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scenes: [Int] { stats?.sceneIDs ?? [0] }
    private var page: Int { min(position ?? 0, scenes.count - 1) }
    private func go(_ target: Int) {
        guard scenes.indices.contains(target) else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.62, bounce: 0.06)) { position = target }
    }

    private func reload() {
        access = EKEventStore.authorizationStatus(for: .event)
        if access != .fullAccess { stats = nil; position = 0 }
        refresh += 1
    }

    private var header: some View {
        HStack(spacing: 16) {
            LogoView(size: 36, paused: reduceMotion)
            Text(verbatim: "Overheard").font(.system(size: 22, weight: .bold, design: .rounded))
            Spacer()
            let current = WrappedStats.calendar.component(.year, from: Date())
            Menu {
                ForEach((current-9...current).reversed(), id: \.self) { value in
                    Button { year = value } label: {
                        if year == value { Label(String(value), systemImage: "checkmark") }
                        else { Text(verbatim: String(value)) }
                    }
                }
            } label: {
                HStack { Image(systemName: "calendar"); Text(verbatim: String(year)); Image(systemName: "chevron.down") }
                    .font(.headline).padding(.horizontal, 16).frame(height: 40)
                    .background(.white.opacity(0.1), in: Capsule())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            RoundButton(icon: "arrow.clockwise") { reload() }.help("Riprova")
            RoundButton(icon: "xmark") { WrappedWindow.close() }.help("Chiudi")
        }
    }

    private func primary(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                Image(systemName: icon)
            }
            .font(.system(size: 16, weight: .bold, design: .rounded))
            .foregroundStyle(.black).padding(.horizontal, 24).frame(height: 48)
            .background(WrappedPalette.flame, in: Capsule())
            .shadow(color: WrappedPalette.coral.opacity(0.32), radius: 16)
        }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
    }

    private func footer(_ stats: WrappedStats) -> some View {
        HStack(spacing: 18) {
            if page > 0 {
                RoundButton(icon: "arrow.up") { go(page-1) }.help("Indietro")
            }
            Text(verbatim: "0\(page + 1)  /  0\(scenes.count)").font(.headline.monospacedDigit()).opacity(0.7)
            Spacer()
            if page == scenes.count - 1 {
                primary("Salva PNG…", icon: "square.and.arrow.down") { save(stats) }
            } else {
                primary("Avanti", icon: "arrow.down") { go(page+1) }
            }
        }
        .overlay {
            HStack(spacing: 0) {
                ForEach(scenes.indices, id: \.self) { i in
                    Button { go(i) } label: {
                        Capsule().fill(page == i ? WrappedPalette.accent(scenes[i]) : .white.opacity(0.32))
                            .frame(width: page == i ? 30 : 8, height: 8).padding(7).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("\(i+1) / \(scenes.count)")
                }
            }.animation(reduceMotion ? nil : .spring(duration: 0.4), value: page)
        }
    }

    private func story(_ stats: WrappedStats) -> some View {
        let reduced = reduceMotion
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(scenes.indices, id: \.self) { i in
                    WrappedScene(stats: stats, year: year, index: scenes[i], active: page == i, motion: !reduceMotion, variant: variant) {
                        variant = (variant + 1) % stats.jokes.count
                    }
                        .containerRelativeFrame([.horizontal, .vertical])
                        .scrollTransition(.interactive, axis: .vertical) { content, phase in
                            content.scaleEffect(reduced || phase.isIdentity ? 1 : 0.87)
                                .opacity(reduced || phase.isIdentity ? 1 : 0.38)
                        }
                        .id(i)
                }
            }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position, anchor: .center)
        .background {
            HStack {
                Button("Indietro") { go(page-1) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("Avanti") { go(page+1) }.keyboardShortcut(.downArrow, modifiers: [])
            }.opacity(0).accessibilityHidden(true).allowsHitTesting(false)
        }
    }

    private var prompt: some View {
        VStack(spacing: 24) {
            WrappedArt(page: 0).frame(maxHeight: 160)
            Text(verbatim: "Meeting Wrapped").font(.system(size: 44, weight: .black, design: .rounded))
            if access != .fullAccess {
                Text("Ricostruisci l’anno dai calendari del Mac, anche prima di installare Overheard. I dati restano sul Mac.")
                    .frame(maxWidth: 460)
                if access == .notDetermined || access == .writeOnly {
                    primary("Consenti", icon: "calendar") {
                        Task { _ = await MeetingCalendar.requestAccess(); reload() }
                    }
                } else {
                    primary("Apri Impostazioni di Sistema", icon: "gearshape") { Permission.calendar.openSettings() }
                }
            } else if stats != nil {
                Text("Nessun impegno trovato").font(.title2.bold())
                Text("Controlla i calendari sincronizzati sul Mac o cambia anno.")
            } else { ProgressView() }
        }
        .multilineTextAlignment(.center).font(.title3)
        .padding(.vertical, 86).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [WrappedPalette.coral.opacity(0.27), .black], center: .center, startRadius: 0, endRadius: 520))
    }

    var body: some View {
        ZStack {
            Color.black
            if access == .fullAccess, let stats, stats.count > 0 {
                story(stats)
            } else { prompt }
            VStack {
                header
                Spacer()
                if access == .fullAccess, let stats, stats.count > 0 { footer(stats) }
            }
            .padding(.horizontal, 42).padding(.vertical, 30)
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .onExitCommand { WrappedWindow.close() }
        .onChange(of: year) { variant = 0; stats = nil; position = 0; reload() }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { WrappedWindow.didClose($0.object) }
        .task(id: refresh) {
            guard access == .fullAccess else { return }
            // Keep an EventKit store alive to receive changes even between queries.
            _ = MeetingCalendar.store
            let selected = year
            let job = Task.detached(priority: .userInitiated) { WrappedStats.read(year: selected) }
            let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            guard !Task.isCancelled, year == selected else { return }
            guard MeetingCalendar.authorized else { reload(); return }
            if stats?.sceneIDs != result.sceneIDs { position = 0 }
            stats = result
        }
        .alert("Errore: \(error)", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
            Button("Chiudi") { error = "" }
        }
    }

    @MainActor private func save(_ stats: WrappedStats) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Meeting-Wrapped-\(year).png"
        let renderer = ImageRenderer(content: WrappedPoster(stats: stats, year: year, variant: variant))
        renderer.scale = 2.5
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            error = "PNG"; return
        }
        if panel.runModal() == .OK, let url = panel.url {
            do { try data.write(to: url, options: .atomic) }
            catch { self.error = error.localizedDescription }
        }
    }
}
