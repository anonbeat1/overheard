// Finestra Impostazioni (icona ingranaggio nel pannello), stesso stile nero del pannello.
import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var rec = Recorder.shared
    @ObservedObject var models = LocalModels.shared
    @ObservedObject var widgetLayout = WidgetLayout.shared
    @ObservedObject var widget = WidgetController.shared
    @AppStorage("label.meet") private var labelMeet = ""
    @AppStorage("label.teams") private var labelTeams = ""
    @AppStorage("label.slack") private var labelSlack = ""
    @AppStorage("label.altro") private var labelAltro = ""
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @AppStorage(BackgroundCallMode.key) private var backgroundCalls = BackgroundCallMode.off
    @State private var backgroundStatus = BackgroundCalls.service.status
    @State private var backgroundError: String?
    @State private var backgroundNotificationsBlocked = false
    @AppStorage(BackgroundCalls.lastBundleIDKey) private var lastCallBundleID = ""
    @AppStorage(BackgroundCalls.lastDetectionKey) private var lastCallDetection = 0.0

    private var backgroundStatusLabel: LocalizedStringKey {
        guard backgroundCalls != .off else { return "Disattivato" }
        switch backgroundStatus {
        case .enabled:
            return backgroundCalls == .notify && backgroundNotificationsBlocked ? "Notifiche bloccate" : "Monitor attivo"
        case .requiresApproval: return "In attesa di autorizzazione macOS"
        default: return "Monitor non disponibile"
        }
    }

    private func refreshBackgroundStatus() {
        backgroundStatus = BackgroundCalls.service.status
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let blocked = settings.authorizationStatus == .denied || settings.alertSetting == .disabled
            DispatchQueue.main.async { backgroundNotificationsBlocked = blocked }
        }
    }
    private func updateBackgroundCalls(_ mode: BackgroundCallMode) {
        let service = BackgroundCalls.service
        backgroundError = nil
        do {
            if mode == .off {
                if service.status == .enabled || service.status == .requiresApproval { try service.unregister() }
            } else if service.status == .notRegistered || service.status == .notFound {
                try service.register()
            }
        } catch {
            if service.status != .requiresApproval { backgroundError = error.localizedDescription }
        }
        refreshBackgroundStatus()
        if mode == .notify {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
                DispatchQueue.main.async {
                    guard backgroundCalls == .notify else { return }
                    refreshBackgroundStatus()
                    if let error { backgroundError = error.localizedDescription }
                    else if !granted { backgroundNotificationsBlocked = true }
                }
            }
        }
    }

    @AppStorage("myName") private var myName = ""
    @AppStorage("micDevice") private var micDevice = ""
    @AppStorage("keyterms") private var keyterms = ""
    @AppStorage("keywords.enabled") private var keywordsOn = false
    @AppStorage("keywords.list") private var keywordList = ""
    @State private var keywordsDenied = false
    @AppStorage("echoReduction") private var echoReduction = true
    @AppStorage("language") private var language = ""
    @AppStorage("local.model") private var localModel = "2b"
    @AppStorage("transcript.verbatim") private var verbatim = false
    @State private var appLanguage = AppLanguage.selected
    @State private var restartWhenIdle = AppRestart.waiting
    @AppStorage("calendar.enabled") private var calendarOn = false
    @AppStorage("summary.auto") private var summaryAuto = true
    @AppStorage("SUAutomaticallyUpdate") private var autoUpdate = false // la chiave che legge Sparkle
    @AppStorage(ErrorReports.autoKey) private var reportsAuto = false
    @AppStorage("ai.engine") private var aiEngine = "claude"
    @State private var aiTools: [String]?
    @AppStorage("speakers.autoName") private var autoNames = true
    @AppStorage("dock.visible") private var dockVisible = false
    @AppStorage("autoStop.seconds") private var autoStop = 30
    @State private var calendarDenied = false
    @AppStorage("mcp.write") private var mcpWrite = false
    @State private var mcpResult: [String] = []
    @State private var mcpBusy = false
    @State private var mcpConnected = MCPServer.connected()
    @AppStorage("notes.folder") private var notesFolder = ""
    @AppStorage("notes.auto") private var notesAuto = true

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 22)
                .padding(.top, 6)
                .padding(.bottom, 22)
        }
        .frame(minWidth: 440, idealWidth: 460, minHeight: 360, idealHeight: 640)
        .foregroundStyle(.white)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Impostazioni").font(.system(size: 20, weight: .bold))
                Spacer()
                // spostati qui dal pannello (anche nel clic destro sull'icona nella barra)
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: "\(home)/Meetings")) } label: { Label("Cartella", systemImage: "folder") }
                Button(role: .destructive) { NSApp.terminate(nil) } label: { Label("Esci", systemImage: "power") }
            }

            Card {
                Picker("Lingua dell'app", selection: $appLanguage) {
                    Text("Lingua di sistema").tag("")
                    ForEach(AppLanguage.choices, id: \.0) {
                        Text(verbatim: $0.1).tag($0.0)
                    }
                }
                .onChange(of: appLanguage) { _, value in AppLanguage.save(value) }
                if appLanguage != AppLanguage.launched {
                    HStack {
                        Text(restartWhenIdle ? "Riavvio al termine della registrazione o trascrizione."
                                             : "La modifica si applica al riavvio dell'app.")
                            .font(.caption).foregroundStyle(.white.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if restartWhenIdle {
                            Button("Annulla") { AppRestart.cancelWaiting(); restartWhenIdle = false }
                        } else {
                            Button("Applica e riavvia") { AppRestart.requestRelaunch(onWaiting: { restartWhenIdle = true }) }
                        }
                    }
                } else {
                    Text("La modifica si applica alla prossima apertura dell'app.")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(Color.white.opacity(0.1))
                row("Registra automaticamente", "Parte quando Meet, Teams, Slack, Webex o Zoom usano il microfono", $rec.autoDetect)
                Divider().overlay(Color.white.opacity(0.1))
                row("Chiamate WhatsApp, Telegram, FaceTime e Discord", "Registra anche queste chiamate quando usano il microfono", $rec.chatCalls)
                Divider().overlay(Color.white.opacity(0.1))
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ferma dopo la fine della call")
                        Text("Attesa dopo che la call lascia il microfono").font(.caption).foregroundStyle(.white.opacity(0.5))
                    }
                    Spacer()
                    Picker("", selection: $autoStop) {
                        ForEach([10, 20, 30, 60, 120, 300], id: \.self) { s in
                            Text(s < 60 ? "\(s) s" : "\(s / 60) min").tag(s)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                Divider().overlay(Color.white.opacity(0.1))
                row("Apri al login", nil, $atLogin)
                    .onChange(of: atLogin) { _, on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        atLogin = SMAppService.mainApp.status == .enabled
                    }
                Divider().overlay(Color.white.opacity(0.1))
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Quando Overheard è chiusa", selection: $backgroundCalls) {
                        ForEach(BackgroundCallMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .onChange(of: backgroundCalls) { _, mode in updateBackgroundCalls(mode) }
                    Text("Rileva le chiamate nelle app e nei browser tramite l’attività audio.")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                    Text(backgroundStatusLabel).font(.caption.weight(.medium))
                    HStack {
                        Text("Ultima rilevazione")
                        if lastCallDetection > 0, !lastCallBundleID.isEmpty {
                            Text(verbatim: BackgroundCalls.appName(lastCallBundleID))
                            Text(Date(timeIntervalSince1970: lastCallDetection), format: .dateTime.day().month().hour().minute())
                        } else {
                            Text("Mai")
                        }
                    }
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
                    if backgroundCalls == .notify, backgroundNotificationsBlocked {
                        Text("Consenti le notifiche di Overheard nelle Impostazioni di Sistema.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Button("Gestisci notifiche su macOS") { Permission.notifications.openSettings() }
                    if backgroundCalls != .off, backgroundStatus == .requiresApproval {
                        Button("Apri Elementi login") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    if let backgroundError {
                        Text(backgroundError).font(.caption).foregroundStyle(.orange)
                    }
                }
                .onAppear { refreshBackgroundStatus() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    refreshBackgroundStatus()
                }
                Divider().overlay(Color.white.opacity(0.1))
                HStack {
                    Button("Rivedi l'introduzione") { Onboarding.showIfNeeded(force: true) }
                    Spacer()
                    Text(verbatim: "v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .font(.caption).foregroundStyle(.white.opacity(0.4))
                    Button("Controlla aggiornamenti…") { Updates.check() }
                }
                row("Installa gli aggiornamenti automaticamente", "Li scarica in background e li installa alla prossima chiusura di Overheard", $autoUpdate)
                Divider().overlay(Color.white.opacity(0.1))
                row("Invia automaticamente gli errori", "Quando qualcosa fallisce manda al supporto un report tecnico: mai audio, trascrizioni, titoli o nomi.", $reportsAuto)
                if ErrorReports.endpoint == nil {
                    Text("Nessun server di segnalazione configurato: gli errori restano sul Mac e puoi inviarli da «Invia segnalazione…».")
                        .font(.caption).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                }
                Button("Apri cartella segnalazioni") {
                    try? FileManager.default.createDirectory(at: ErrorReports.directory, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ErrorReports.directory)
                }
            }

            Card {
                Text("Etichette")
                labelRow("Google Meet", $labelMeet, "es. Cliente A")
                labelRow("Microsoft Teams", $labelTeams, "es. Azienda B")
                labelRow("Slack", $labelSlack, "es. Team interno")
                labelRow("Altro", $labelAltro, "es. Riunioni in presenza")
                Text("Compaiono accanto al nome dell'app nel pannello, nelle notifiche e nella lista dei meeting. Lascia vuoto per non usarle.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Card {
                row("Titoli dal calendario", "Il meeting prende titolo e invitati dall'evento in corso", $calendarOn.onSet { on in
                    guard on, !MeetingCalendar.authorized else { return }
                    Task { @MainActor in
                        let ok = await MeetingCalendar.requestAccess()
                        calendarOn = ok
                        calendarDenied = !ok
                    }
                })
                if calendarDenied {
                    Text("Accesso negato: Impostazioni di Sistema → Privacy e sicurezza → Calendari → Overheard")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(Color.white.opacity(0.1))
                row("Riassunto automatico", "Riassunto, decisioni e cose da fare dopo ogni trascrizione", $summaryAuto)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI per riassunti e chat")
                        Text(aiTools == nil ? "Cerco Claude Code, Codex e Apple Intelligence…"
                             : aiTools!.isEmpty ? "Nessuna trovata: installa Claude Code o Codex, o attiva Apple Intelligence"
                             : aiEngine == "apple" ? "Sul Mac, senza account: riassunti più semplici per le call lunghe"
                             : "Usa il login che hai già fatto nel Terminale")
                            .font(.caption).foregroundStyle(aiTools?.isEmpty == true ? .orange : .white.opacity(0.5))
                    }
                    Spacer()
                    if let tools = aiTools, !tools.isEmpty {
                        Picker("", selection: $aiEngine) {
                            ForEach(tools, id: \.self) { Text(verbatim: AIChat.name($0)).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                .task {
                    let found = await Task.detached { AIChat.installed() }.value
                    aiTools = found
                    if !found.contains(aiEngine), let first = found.first { aiEngine = first }
                }
                Divider().overlay(Color.white.opacity(0.1))
                row("Nomi dei parlanti automatici", "Con il riassunto, l'AI sostituisce \"Parlante N\" col nome quando nel discorso è chiaro (si presenta o viene chiamato per nome)", $autoNames)
                    .disabled(!summaryAuto)
                Divider().overlay(Color.white.opacity(0.1))
                row("Mostra nel Dock", "Icona nel Dock e barra dei menu, oltre all'icona in alto", $dockVisible.onSet { _ in
                    MainActor.assumeIsolated { AppDelegate.applyDock() }
                })
                Divider().overlay(Color.white.opacity(0.1))
                HStack {
                    Text("Segna un momento importante").foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Text("⌃⌥M").font(.callout.monospaced()).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }
                Divider().overlay(Color.white.opacity(0.1))
                row("Avvisami quando qualcuno dice…", "Durante la call ascolta gli altri sul Mac e, quando dicono una di queste parole, manda una notifica e segna il momento. Il testo ascoltato non viene salvato.", $keywordsOn.onSet { on in
                    keywordsDenied = false
                    guard on, !KeywordAlerts.authorized else { return }
                    Task { @MainActor in
                        let ok = await KeywordAlerts.requestAccess()
                        keywordsOn = ok
                        keywordsDenied = !ok
                    }
                })
                if keywordsOn {
                    TextField("il tuo nome, scadenza, budget", text: $keywordList)
                        .textFieldStyle(.plain).padding(8)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    Text("Separate da virgola. Vale dalla prossima registrazione.")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                    if !KeywordAlerts.languageSupported {
                        Text("La lingua delle riunioni non si può ascoltare sul Mac: scegline un'altra in Trascrizione, o aggiungila in Impostazioni di Sistema → Tastiera → Dettatura.")
                            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if keywordsDenied {
                    Text("Accesso negato: Impostazioni di Sistema → Privacy e sicurezza → Riconoscimento vocale → Overheard")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }

            Card {
                Text("Widget riepilogo")
                row("Mostra il widget", "Pannello flottante con registrazione e riepilogo delle sessioni",
                    Binding(get: { widget.isVisible }, set: { $0 ? widget.show() : widget.hide() }))
                row("Sempre in primo piano", "Altrimenti resta sulla scrivania, sotto le finestre", $widget.onTop)
                Text("Sezioni del widget").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
                ForEach(widgetLayout.entries) { entry in
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(get: { entry.enabled }, set: { widgetLayout.setEnabled(entry.section, $0) }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        Text(entry.section.title)
                        Spacer()
                        Button { widgetLayout.move(entry.section, by: -1) } label: { Image(systemName: "chevron.up") }
                            .help("Sposta su").disabled(entry == widgetLayout.entries.first)
                        Button { widgetLayout.move(entry.section, by: 1) } label: { Image(systemName: "chevron.down") }
                            .help("Sposta giù").disabled(entry == widgetLayout.entries.last)
                    }
                    .buttonStyle(.plain)
                }
            }

            Card {
                Text("Claude e altre AI (MCP)")
                Text("Rende i tuoi meeting disponibili in Claude Desktop, Claude Code e Codex: \"prepara la mail di follow-up del meeting di ieri\". Tutto in locale, niente esce dal Mac se non quello che chiedi all'AI.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(mcpBusy ? "Collego…" : mcpConnected.isEmpty ? "Collega a Claude" : "Ricollega") {
                        mcpBusy = true
                        Task.detached {
                            let r = MCPServer.install()
                            await MainActor.run { mcpResult = r; mcpBusy = false; mcpConnected = MCPServer.connected() }
                        }
                    }
                    .disabled(mcpBusy)
                    Spacer()
                    if !mcpResult.isEmpty {
                        Text(mcpResult.joined(separator: "  ")).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                    } else if !mcpConnected.isEmpty {
                        Label(String(localized: "Collegato: ") + mcpConnected.joined(separator: ", "), systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green).lineLimit(2)
                    }
                }
                row("Permetti azioni", "Spuntare cose da fare, avviare/fermare la registrazione, segnare momenti", $mcpWrite)
            }

            Card {
                Text("Note (Obsidian, Logseq, Notion…)")
                HStack {
                    Image(systemName: "folder").foregroundStyle(.white.opacity(0.5))
                    Text(notesFolder.isEmpty ? String(localized: "Nessuna cartella") : (notesFolder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.white.opacity(notesFolder.isEmpty ? 0.5 : 0.85))
                    Spacer()
                    if !notesFolder.isEmpty { Button("Rimuovi") { notesFolder = "" } }
                    Button("Scegli…") { if let f = SettingsView.chooseNotesFolder() { notesFolder = f.path } }
                }
                if !notesFolder.isEmpty { row("Esporta automaticamente", "Dopo ogni trascrizione e modifica", $notesAuto) }
                Text("Ogni meeting diventa una nota markdown con data, partecipanti e transcript. Per Notion: Importa → Markdown.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            }

            CloudSettingsView()

            Card {
                Text("La tua voce")
                TextField("Il tuo nome, es. Mario", text: $myName)
                    .textFieldStyle(.roundedBorder)
                Text("Etichetta della tua voce (microfono) nei transcript").font(.caption).foregroundStyle(.white.opacity(0.5))
                Picker("Microfono", selection: $micDevice) {
                    Text("Integrato del Mac (consigliato)").tag("")
                    ForEach(MicCapture.deviceNames(), id: \.self) { Text($0).tag($0) }
                }
                Text("Le cuffie Bluetooth come microfono abbassano la qualità dell'audio durante le call.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            }

            Card {
                Text("Trascrizione")
                Picker("", selection: $rec.engine.onSet { if $0 == "local", !models.ready, LocalModels.supported { models.download(variant: localModel) } }) {
                    Text("ElevenLabs").tag("elevenlabs")
                    Text("Sul Mac (Cohere)").tag("local")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Picker("Lingua delle riunioni", selection: $language) {
                    Text("Automatica").tag("")
                    ForEach([
                        ("it", "Italiano"), ("en", "English"), ("es", "Español"), ("fr", "Français"),
                        ("de", "Deutsch"), ("pt", "Português"), ("nl", "Nederlands"), ("pl", "Polski"),
                        ("el", "Ελληνικά"), ("ar", "العربية"), ("ja", "日本語"), ("zh", "中文"),
                        ("ko", "한국어"), ("vi", "Tiếng Việt"),
                    ], id: \.0) {
                        Text(verbatim: $0.1).tag($0.0)
                    }
                }
                row("Riduci l'eco", "Se usi le casse invece delle cuffie: toglie dal microfono la voce degli altri", $echoReduction)
                row("Testo pulito", "Rimuove intercalari ed esitazioni; disattiva per trascrizione fedele parola per parola",
                    Binding(get: { !verbatim }, set: { verbatim = !$0 }))
                Text(rec.engine == "elevenlabs"
                     ? "Più precisa, riconosce bene nomi e dialetto. L'audio viene inviato a ElevenLabs (cloud); se non risponde si usa Cohere sul Mac."
                     : "Privata: l'audio non esce dal Mac. Meno precisa su nomi propri e parlato veloce.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)

                if rec.engine == "local" {
                    Divider().overlay(Color.white.opacity(0.1))
                    Picker("Modello sul Mac", selection: $localModel.onSet { models.select($0, autoDownload: false) }) {
                        Text(verbatim: "Cohere Transcribe 2 (2B)").tag("2b")
                        Text(verbatim: "Cohere Transcribe 2 Nano").tag("nano")
                    }
                    Text(localModel == "nano"
                         ? "Veloce e leggero (450M parametri, ~700 MB). Ideale con 8 GB di RAM."
                         : "Massima precisione (2B parametri, ~2,5 GB), con timestamp parola per parola.")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                    if !LocalModels.supported {
                        Label("Richiede macOS 15 o successivo", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else if let p = models.progress {
                        ProgressView(value: p) { Text("Download modelli · \(models.phase)").font(.caption) }
                            currentValueLabel: {
                                Text(localModel == "nano" ? "\(Int(p * 100))% di ~700 MB" : "\(Int(p * 100))% di ~2,5 GB")
                                    .font(.caption).foregroundStyle(.white.opacity(0.5))
                            }
                    } else if models.ready {
                        Label("Modelli scaricati, pronta all'uso", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    } else {
                        HStack {
                            Text(localModel == "nano"
                                 ? "Servono i modelli di trascrizione (~700 MB, una volta sola)"
                                 : "Servono i modelli di trascrizione (~2,5 GB, una volta sola)")
                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                            Spacer()
                            Button("Scarica") { models.download(variant: localModel) }
                        }
                        if let e = models.error { Text("Errore: \(e)").font(.caption).foregroundStyle(.red) }
                    }
                }

                if rec.engine == "elevenlabs" {
                    Divider().overlay(Color.white.opacity(0.1))
                    Text("Chiave API ElevenLabs")
                    ElevenLabsKeyField()

                    Divider().overlay(Color.white.opacity(0.1))
                    Text("Parole chiave")
                    TextEditor(text: $keyterms)
                        .font(.callout)
                        .frame(height: 110)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    Text("Nomi di persone, aziende e progetti da scrivere correttamente, uno per riga (+20% di costo)")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                }
            }
        }
    }

    /// Cartella delle note (es. un vault Obsidian); usata anche dal pulsante Esporta del transcript
    @MainActor static func chooseNotesFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Usa questa cartella")
        panel.message = String(localized: "Dove salvare le note dei meeting (es. il tuo vault Obsidian)")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        UserDefaults.standard.set(url.path, forKey: "notes.folder")
        return url
    }

    func labelRow(_ app: LocalizedStringKey, _ text: Binding<String>, _ placeholder: LocalizedStringKey) -> some View {
        HStack {
            Text(app).frame(width: 120, alignment: .leading).foregroundStyle(.white.opacity(0.7))
            TextField(placeholder, text: text).textFieldStyle(.roundedBorder)
        }
    }

    func row(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey?, _ isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.5)) }
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

/// Chiave ElevenLabs: si salva da sola appena incollata (o con Invio), e mostra l'esito vero del Portachiavi
struct ElevenLabsKeyField: View {
    @State private var key = ""
    @State private var saved = Keychain.hasElevenLabsKey
    @State private var failed: String?
    @State private var check: Check = .idle
    enum Check: Equatable { case idle, running, ok, error(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SecureField(saved ? "•••••••• (salvata nel Portachiavi)" : "Chiave API ElevenLabs (sk_…)", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                    .onChange(of: key) { _, k in if k.hasPrefix("sk_"), k.count >= 40 { save() } } // incollata
                Button("Salva", action: save).disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                if saved {
                    Button("Verifica") { verify() }.disabled(check == .running)
                    Button("Rimuovi") { Keychain.setElevenLabsKey(nil); saved = false; check = .idle }
                }
            }
            HStack(alignment: .top, spacing: 4) {
                switch (failed, check) {
                case let (f?, _):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Chiave non salvata: \(f)")
                case (nil, .running):
                    ProgressView().controlSize(.mini)
                    Text("Verifico la chiave con ElevenLabs…")
                case (nil, .ok):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Chiave funzionante")
                case let (nil, .error(e)):
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    Text(e).fixedSize(horizontal: false, vertical: true)
                default:
                    Image(systemName: saved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(saved ? .green : .orange)
                    Text(saved ? "Chiave configurata" : "Crea una chiave su elevenlabs.io → API Keys (permesso Speech to Text)")
                }
            }
            .font(.caption).foregroundStyle(.white.opacity(0.7))
        }
        .onAppear { saved = Keychain.elevenLabsKey != nil }
    }

    private func save() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        failed = Keychain.setElevenLabsKey(k)
        saved = failed == nil
        key = ""
        if saved { verify() }
    }

    private func verify() {
        guard let k = Keychain.elevenLabsKey else { saved = false; return }
        check = .running
        Task {
            let err = await Transcriber.testElevenLabs(key: k)
            check = err.map { .error($0) } ?? .ok
        }
    }
}

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        let w = window ?? {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 640),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.backgroundColor = .black
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.title = "Impostazioni"
            w.center()
            window = w
            return w
        }()
        // vista nuova a ogni apertura: rilegge cosa è installato (Claude, Codex, Apple Intelligence attivata nel frattempo)
        if !w.isVisible { w.contentView = NSHostingView(rootView: SettingsView()) }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

extension Binding {
    /// Esegue `action` dopo ogni scrittura (es. avviare il download quando si sceglie "Sul Mac")
    func onSet(_ action: @escaping (Value) -> Void) -> Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0; action($0) })
    }
}
