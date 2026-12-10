import AppKit
import ServiceManagement
import SwiftUI

/// State behind the settings window; every change is written to Prefs (or Keychain) right away.
/// No @State anywhere: the Command Line Tools lack the SwiftUI macro plugin it needs.
@MainActor
final class SettingsModel: ObservableObject {
    /// True while reload() copies Prefs in, so side effects do not fire.
    private var loading = false

    /// The interface language; `language` below is the language of the calls.
    @Published var uiLanguage = L10n.Choice.system {
        didSet {
            guard !loading, uiLanguage != oldValue else { return }
            L10n.choice = uiLanguage
            // After this update of the picker: the windows get new views.
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .rozmovaLanguageChanged, object: nil)
            }
        }
    }
    @Published var folderPath = ""
    @Published var hasLastRecording = false
    @Published var recordScreen = true { didSet { if !loading { Prefs.recordScreen = recordScreen } } }
    /// CaptureSource.rawValue: "main", "display:<id>" or "window".
    @Published var captureSource = "main" {
        didSet { if !loading { Prefs.captureSource = CaptureSource(rawValue: captureSource) } }
    }
    @Published var hotKey = true {
        didSet {
            guard !loading else { return }
            Prefs.hotKey = hotKey
            NotificationCenter.default.post(name: .rozmovaHotKeyChanged, object: nil)
        }
    }
    @Published var remindMeetings = true { didSet { if !loading { Prefs.remindMeetings = remindMeetings } } }
    @Published var checkUpdates = true { didSet { if !loading { Prefs.checkUpdates = checkUpdates } } }
    @Published var cleanupDays = 14 {
        didSet {
            guard !loading else { return }
            Prefs.cleanupDays = cleanupDays
            Cleanup.run(olderThanDays: cleanupDays)
            refreshUsage()
        }
    }
    @Published var technicalUsage = ""
    @Published var splitVoices = true { didSet { if !loading { Prefs.splitVoices = splitVoices } } }
    @Published var autoMode = AutoMode.ask { didSet { if !loading { Prefs.autoMode = autoMode } } }
    @Published var ignoredApps: [String] = [] { didSet { if !loading { Prefs.ignoredApps = ignoredApps } } }
    @Published var launchAtLogin = false {
        didSet {
            guard !loading, launchAtLogin != oldValue else { return }
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                Log.info("launch at login failed: \(error)")
            }
        }
    }
    @Published var engine = SpeechEngine.parakeet {
        didSet {
            guard !loading else { return }
            Prefs.engine = engine
            if engine == .parakeet {
                Task.detached(priority: .background) { await Parakeet.prefetch() }
            }
        }
    }
    @Published var language = "uk" { didSet { if !loading { Prefs.language = language } } }
    @Published var groqModel = "" { didSet { if !loading { Prefs.groqModel = groqModel } } }
    @Published var groqKey = "" {
        didSet { if !loading { Keychain.set(groqKey.trimmingCharacters(in: .whitespacesAndNewlines), for: Keychain.groqKey) } }
    }

    @Published var claudeKey = "" {
        didSet { if !loading { Keychain.set(claudeKey.trimmingCharacters(in: .whitespacesAndNewlines), for: Keychain.claudeKey) } }
    }
    @Published var autoAnalysis = true { didSet { if !loading { Prefs.autoAnalysis = autoAnalysis } } }

    func reload() {
        loading = true
        defer { loading = false }
        uiLanguage = L10n.choice
        folderPath = (Prefs.recordingsFolder.path as NSString).abbreviatingWithTildeInPath
        hasLastRecording = Prefs.lastRecording.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        recordScreen = Prefs.recordScreen
        captureSource = Prefs.captureSource.rawValue
        hotKey = Prefs.hotKey
        remindMeetings = Prefs.remindMeetings
        checkUpdates = Prefs.checkUpdates
        cleanupDays = Prefs.cleanupDays
        splitVoices = Prefs.splitVoices
        refreshUsage()
        autoMode = Prefs.autoMode
        ignoredApps = Prefs.ignoredApps
        launchAtLogin = SMAppService.mainApp.status == .enabled
        engine = Prefs.engine
        language = Prefs.language
        groqModel = Prefs.groqModel
        groqKey = Keychain.get(Keychain.groqKey) ?? ""
        claudeKey = Keychain.get(Keychain.claudeKey) ?? ""
        autoAnalysis = Prefs.autoAnalysis
    }

    /// Displays other than the main one, for "Що знімати".
    var otherDisplays: [DisplayChoice] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  number.uint32Value != CGMainDisplayID() else { return nil }
            return DisplayChoice(id: CaptureSource.display(number.uint32Value).rawValue, name: screen.localizedName)
        }
    }

    func refreshUsage() {
        let usage = Cleanup.usage()
        let size = ByteCountFormatter.string(fromByteCount: usage.bytes, countStyle: .file)
        technicalUsage = usage.calls == 0 ? tr("Порожньо", "Empty") : tr("\(size), дзвінків: \(usage.calls)", "\(size), calls: \(usage.calls)")
    }

    func cleanNow() {
        Cleanup.runNow()
        refreshUsage()
    }

    func showTechnicalFolder() {
        try? FileManager.default.createDirectory(at: Prefs.rawFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Prefs.rawFolder)
    }

    func showHistoryFolder() {
        try? FileManager.default.createDirectory(at: Prefs.historyFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Prefs.historyFolder)
    }

    func showRecordings() {
        try? FileManager.default.createDirectory(at: Prefs.recordingsFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Prefs.recordingsFolder)
    }

    func showLastRecording() {
        guard let folder = Prefs.lastRecording else { return }
        NSWorkspace.shared.open(folder)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.message = tr("Куди складати записи. Можна обрати теку на зовнішньому диску.",
                           "Where to keep recordings. A folder on an external drive works too.")
        panel.prompt = tr("Обрати", "Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Prefs.recordingsFolder
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        Prefs.recordingsFolder = folder
        reload()
    }
}

struct DisplayChoice: Identifiable {
    let id: String
    let name: String
}

@MainActor
final class SettingsWindowController {
    let model = SettingsModel()
    private var window: NSWindow?

    func show() {
        model.reload()
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 440),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = Self.title
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            self.window = window
        }
        if let window { DockPresence.show(window) }
    }

    private static var title: String { tr("Налаштування Rozmova", "Rozmova Settings") }

    /// After the interface language changed: new title and views, same place.
    func relocalize() {
        guard let window else { return }
        let frame = window.frame
        window.title = Self.title
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        window.setFrame(frame, display: true)
        model.reload()
    }
}

// MARK: - Views

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView {
            RecordingsSettings(model: model)
                .tabItem { Label(tr("Записи", "Recordings"), systemImage: "folder") }
            CallSettings(model: model)
                .tabItem { Label(tr("Дзвінки", "Calls"), systemImage: "phone") }
            SpeechSettings(model: model)
                .tabItem { Label(tr("Розпізнавання", "Speech"), systemImage: "waveform") }
        }
        .padding(16)
        .frame(width: 560, height: 440)
        .environment(\.locale, L10n.locale)
    }
}

private struct Hint: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct RecordingsSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Picker("Мова інтерфейсу / Interface language", selection: $model.uiLanguage) {
                Text(tr("Як у системі", "System")).tag(L10n.Choice.system)
                Text("Українська").tag(L10n.Choice.uk)
                Text("English").tag(L10n.Choice.en)
            }
            Section {
                LabeledContent(tr("Тека", "Folder")) {
                    Text(model.folderPath)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack {
                    Button(tr("Показати у Finder", "Show in Finder")) { model.showRecordings() }
                    Button(tr("Змінити…", "Change…")) { model.chooseFolder() }
                    Spacer()
                    if model.hasLastRecording {
                        Button(tr("Останній запис", "Last Recording")) { model.showLastRecording() }
                    }
                }
            } header: {
                Text(tr("Де лежать записи", "Where recordings are"))
            } footer: {
                Hint(tr("""
                    Кожен дзвінок — тека «Call_2026-10-11_21-15» з двома файлами тієї ж назви: \
                    .mp4 — екран зі звуком, .m4a — аудіо обох сторін. Розшифровки й статистика \
                    живуть у програмі («Мої дзвінки»).
                    """, """
                    Each call is a folder like “Call_2026-10-11_21-15” with two files of the same name: \
                    .mp4 is the screen with sound, .m4a is the audio of both sides. Transcripts and \
                    statistics live in the app (“My Calls”).
                    """))
            }
            Section {
                Toggle(tr("Записувати екран", "Record the screen"), isOn: $model.recordScreen)
                Picker(tr("Що знімати", "What to capture"), selection: $model.captureSource) {
                    Text(tr("Головний дисплей", "Main display")).tag(CaptureSource.mainDisplay.rawValue)
                    ForEach(model.otherDisplays) { display in
                        Text(display.name).tag(display.id)
                    }
                    Text(tr("Вікно програми дзвінка", "Call app's window")).tag(CaptureSource.callWindow.rawValue)
                }
                .disabled(!model.recordScreen)
                Hint(model.captureSource == CaptureSource.callWindow.rawValue
                     ? tr("Знімає вікно Zoom, Meet чи іншої програми дзвінка на будь-якому моніторі: демонстрацію екрана співрозмовника видно завжди. Якщо вікна немає, пишеться головний дисплей.",
                          "Captures the Zoom, Meet or other call window on any monitor, so a shared screen is always visible. Without that window the main display is recorded.")
                     : tr("30 кадрів/с, до 1920×1200, зі звуком розмови: до ~1,4 ГБ за годину, статичні слайди — менше.",
                          "30 fps, up to 1920×1200, with call audio: up to ~1.4 GB an hour, less for static slides."))
            }
            Section {
                LabeledContent(tr("Зараз займають", "Currently using"), value: model.technicalUsage)
                Picker(tr("Видаляти старші за", "Delete older than"), selection: $model.cleanupDays) {
                    Text(tr("1 тиждень", "1 week")).tag(7)
                    Text(tr("2 тижні", "2 weeks")).tag(14)
                    Text(tr("1 місяць", "1 month")).tag(30)
                    Text(tr("Не видаляти", "Never delete")).tag(0)
                }
                HStack {
                    Button(tr("Показати у Finder", "Show in Finder")) { model.showTechnicalFolder() }
                    Spacer()
                    Button(tr("Очистити зараз", "Clean Up Now")) { model.cleanNow() }
                }
            } header: {
                Text(tr("Технічні файли", "Technical files"))
            } footer: {
                Hint(tr("""
                    Окремі доріжки кожного дзвінка. Потрібні лише для «Розшифрувати заново». \
                    Відео, аудіо, розшифровки й статистику очищення не чіпає ніколи.
                    """, """
                    Separate tracks of each call, needed only for “Transcribe Again”. \
                    Cleanup never touches video, audio, transcripts or statistics.
                    """))
            }
            Section {
                HStack {
                    Text(tr("Зберігаються завжди, кілька КБ на дзвінок.", "Always kept, a few KB per call."))
                    Spacer()
                    Button(tr("Показати у Finder", "Show in Finder")) { model.showHistoryFolder() }
                }
            } header: {
                Text(tr("Розшифровки (.txt) і статистика", "Transcripts (.txt) and statistics"))
            }
        }
        .formStyle(.grouped)
    }
}

private struct CallSettings: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var calendar = CalendarEvents.shared

    var body: some View {
        Form {
            Picker(tr("Коли починається дзвінок", "When a call starts"), selection: $model.autoMode) {
                Text(tr("Питати віконцем", "Ask with a popup")).tag(AutoMode.ask)
                Text(tr("Записувати одразу", "Record right away")).tag(AutoMode.auto)
                Text(tr("Нічого не робити", "Do nothing")).tag(AutoMode.off)
            }
            Toggle(tr("Запускати при вході в систему", "Launch at login"), isOn: $model.launchAtLogin)
            Toggle(tr("Гаряча клавіша \(HotKey.recordShortcut): почати / зупинити запис", "Shortcut \(HotKey.recordShortcut): start / stop recording"), isOn: $model.hotKey)
            Toggle(tr("Перевіряти оновлення на GitHub", "Check GitHub for updates"), isOn: $model.checkUpdates)
            Section {
                if model.ignoredApps.isEmpty {
                    Hint(tr("Порожньо. Програма потрапляє сюди кнопкою «Це не дзвінок» у віконці.",
                            "Empty. The “Not a call” button in the popup adds an app here."))
                }
                ForEach(model.ignoredApps, id: \.self) { id in
                    HStack {
                        Text(Self.name(for: id))
                        Spacer()
                        Button {
                            model.ignoredApps.removeAll { $0 == id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text(tr("Не вважати дзвінком", "Not calls"))
            } footer: {
                Hint(tr("Програми для диктування (Superwhisper, MacWhisper, Wispr Flow…) пропускаються завжди.",
                        "Dictation apps (Superwhisper, MacWhisper, Wispr Flow…) are always skipped."))
            }
            Section {
                if calendar.hasAccess {
                    Label(tr("Підключено", "Connected"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Toggle(tr("Нагадувати за хвилину до онлайн-зустрічі", "Remind me a minute before online meetings"), isOn: $model.remindMeetings)
                } else {
                    Button(calendar.canAsk ? tr("Підключити Календар", "Connect Calendar") : tr("Відкрити налаштування приватності", "Open Privacy Settings")) {
                        if calendar.canAsk {
                            Task { await calendar.requestAccess() }
                        } else {
                            calendar.openPrivacySettings()
                        }
                    }
                }
            } header: {
                Text(tr("Календар macOS", "macOS Calendar"))
            } footer: {
                Hint(tr("""
                    Зустрічі видно в «Мої дзвінки» → «Календар», а дзвінок, що йшов під час події, \
                    отримує її назву. Онлайн-зустріч — подія з посиланням на Zoom, Meet, Teams чи \
                    FaceTime. Rozmova лише читає календар.
                    """, """
                    Meetings appear in “My Calls” → “Calendar”, and a call made during an event \
                    takes its name. An online meeting is an event with a Zoom, Meet, Teams or \
                    FaceTime link. Rozmova only reads the calendar.
                    """))
            }
        }
        .formStyle(.grouped)
    }

    private static func name(for bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID
    }
}

private struct SpeechSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Picker(tr("Рушій", "Engine"), selection: $model.engine) {
                Text(tr("Parakeet — на Маці, безкоштовно", "Parakeet: on this Mac, free")).tag(SpeechEngine.parakeet)
                Text(tr("Groq — у хмарі", "Groq: in the cloud")).tag(SpeechEngine.groq)
            }
            Picker(tr("Мова розмов", "Call language"), selection: $model.language) {
                Text("Українська").tag("uk")
                Text("English").tag("en")
                Text(tr("Визначати автоматично", "Detect automatically")).tag("auto")
            }
            if model.language == "auto" {
                Hint(tr("Для розмов українською краще обрати «Українська»: в автоматичному режимі нечітка мова іноді стає англійськими словами.",
                        "For calls in Ukrainian pick “Українська”: in automatic mode unclear speech sometimes turns into English words."))
            }
            Toggle(tr("Розрізняти співрозмовників за голосом", "Tell speakers apart by voice"), isOn: $model.splitVoices)
            Hint(tr("«Співрозмовник 1», «Співрозмовник 2»… Це здогадка: схожі голоси можуть злитися. «Я» — завжди точно.",
                    "“Speaker 1”, “Speaker 2”… This is a guess: similar voices can merge. “Me” is always certain."))
            if model.engine == .parakeet {
                Hint(tr("NVIDIA Parakeet на Neural Engine. Модель ~0,6 ГБ качається один раз, далі працює без інтернету.",
                        "NVIDIA Parakeet on the Neural Engine. The ~0.6 GB model downloads once, then works offline."))
            } else {
                Section {
                    SecureField(tr("Ключ Groq API", "Groq API key"), text: $model.groqKey, prompt: Text("gsk_…"))
                    Picker(tr("Модель", "Model"), selection: $model.groqModel) {
                        Text(tr("whisper-large-v3 (точніша)", "whisper-large-v3 (more accurate)")).tag("whisper-large-v3")
                        Text(tr("whisper-large-v3-turbo (дешевша)", "whisper-large-v3-turbo (cheaper)")).tag("whisper-large-v3-turbo")
                    }
                } footer: {
                    Hint(tr("Ключ: console.groq.com → API Keys. Зберігається в Keychain.",
                             "Key: console.groq.com → API Keys. Stored in Keychain."))
                }
            }
            Section {
                SecureField(tr("Ключ Claude API", "Claude API key"), text: $model.claudeKey, prompt: Text("sk-ant-…"))
                Toggle(tr("Аналіз після кожного дзвінка", "Analyze after every call"), isOn: $model.autoAnalysis)
            } header: {
                Text(tr("Звіт про дзвінок", "Call report"))
            } footer: {
                Hint(tr("""
                Claude читає готову розшифровку й пише докладний звіт: усі обговорені питання, \
                домовленості, хто що робить. Звук нікуди не йде, лише текст. ≈ $0,15–0,30 за годину \
                розмови. Ключ: platform.claude.com → API keys. Зберігається в Keychain.
                """, """
                Claude reads the finished transcript and writes a detailed report: every topic, \
                agreements, who does what. Only text is sent, never audio. About $0.15–0.30 per hour \
                of talk. Key: platform.claude.com → API keys. Stored in Keychain.
                """))
            }
        }
        .formStyle(.grouped)
    }
}
