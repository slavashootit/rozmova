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
    /// Why the last update check failed; nil when it worked.
    @Published var updateError: String?
    var retryUpdateCheck: (() -> Void)?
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
    @Published var aiProvider = AIProvider.anthropic { didSet { if !loading { Prefs.aiProvider = aiProvider } } }
    @Published var aiModels: [AIProvider: String] = [:] {
        didSet {
            guard !loading else { return }
            for provider in AIProvider.allCases where aiModels[provider] != oldValue[provider] {
                Prefs.setAIModel(aiModels[provider] ?? "", for: provider)
            }
        }
    }
    @Published var aiBaseURL = "" { didSet { if !loading { Prefs.aiBaseURL = aiBaseURL } } }
    @Published var autoAnalysis = true { didSet { if !loading { Prefs.autoAnalysis = autoAnalysis } } }
    /// The section picked in the side list.
    @Published var section = SettingsSection.general
    /// Keychain accounts that hold a key. The values are never read into the window.
    @Published var savedKeys: Set<String> = []
    /// The account whose key field is open, and what is typed into it.
    @Published var editingKey: String?
    @Published var keyDraft = ""

    /// Saves what was typed; an empty value removes the key.
    func saveKey(_ account: String, value: String) {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(value, for: account)
        if value.isEmpty { savedKeys.remove(account) } else { savedKeys.insert(account) }
        closeKeyField()
    }

    func closeKeyField() {
        editingKey = nil
        keyDraft = ""
    }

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
        aiProvider = Prefs.aiProvider
        savedKeys = Set(([Keychain.groqKey] + AIProvider.allCases.filter { $0 != .apple }.map(\.keychainAccount))
            .filter(Keychain.exists))
        closeKeyField()
        aiModels = Dictionary(uniqueKeysWithValues: AIProvider.allCases.map { ($0, Prefs.aiModel($0) ?? "") })
        aiBaseURL = Prefs.aiBaseURL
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
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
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

/// The side list of the settings window.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general, recordings, calls, speech, report

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("Загальне", "General")
        case .recordings: return tr("Записи", "Recordings")
        case .calls: return tr("Дзвінки", "Calls")
        case .speech: return tr("Розпізнавання", "Speech")
        case .report: return tr("Звіт", "Report")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .recordings: return "folder"
        case .calls: return "phone"
        case .speech: return "text.bubble"
        case .report: return "doc.text"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            list
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(model.section.title).font(DS.title(22)).accessibilityAddTraits(.isHeader)
                    page
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(model.section)
        }
        .frame(width: 720, height: 520)
        .background(DS.background)
        .toggleStyle(.switch)
        .controlSize(.regular)
        .dsWindow()
        .environment(\.locale, L10n.locale)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsSection.allCases) { section in
                let on = model.section == section
                Button {
                    model.closeKeyField()
                    model.section = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbol)
                            .foregroundStyle(on ? DS.accent : DS.tertiary)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        Text(section.title).font(DS.font(13, on ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
                    .background(RoundedRectangle(cornerRadius: 10).fill(on ? DS.active : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(12)
        .frame(width: 200)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DS.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(DS.border).frame(width: 1) }
    }

    @ViewBuilder private var page: some View {
        switch model.section {
        case .general: GeneralSettings(model: model)
        case .recordings: RecordingsSettings(model: model)
        case .calls: CallSettings(model: model)
        case .speech: SpeechSettings(model: model)
        case .report: ReportSettings(model: model)
        }
    }
}

private struct Hint: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(DS.font(12))
            .foregroundStyle(DS.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A titled card with an optional note under it.
private struct Block<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(DS.title(14)).accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(radius: 12)
            if let note { Hint(note) }
        }
    }
}

/// A label on the left, its control on the right.
private struct Row<Control: View>: View {
    let label: String
    @ViewBuilder var control: Control

    init(_ label: String, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(DS.font(13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            control.font(DS.font(13))
        }
        .frame(minHeight: 28)
    }
}

private struct Switch: View {
    let label: String
    @Binding var isOn: Bool

    init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        _isOn = isOn
    }

    var body: some View {
        Row(label) { Toggle(label, isOn: $isOn).labelsHidden() }
    }
}

private extension View {
    /// A text field in the look of the cards.
    func field() -> some View {
        textFieldStyle(.plain)
            .font(DS.font(13))
            .autocorrectionDisabled()
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .card(radius: 8, fill: DS.background, border: DS.borderStrong)
    }

    func smallButton() -> some View { buttonStyle(DSButtonStyle(height: 32)) }
}

/// A key is never shown: only whether one is saved, with a way to replace or remove it.
private struct KeyRow: View {
    @ObservedObject var model: SettingsModel
    let account: String
    let label: String
    let prompt: String

    var body: some View {
        if model.editingKey == account {
            VStack(alignment: .leading, spacing: 8) {
                Text(label).font(DS.font(13))
                SecureField(label, text: $model.keyDraft, prompt: Text(prompt)).labelsHidden().field()
                HStack {
                    Button(tr("Зберегти", "Save")) { model.saveKey(account, value: model.keyDraft) }
                        .smallButton()
                        .disabled(model.keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button(tr("Скасувати", "Cancel")) { model.closeKeyField() }.smallButton()
                    Spacer()
                    if model.savedKeys.contains(account) {
                        Button(tr("Видалити ключ", "Remove Key")) { model.saveKey(account, value: "") }
                            .buttonStyle(DSButtonStyle(kind: .danger, height: 32))
                    }
                }
            }
        } else {
            let saved = model.savedKeys.contains(account)
            Row(label) {
                HStack(spacing: 10) {
                    if saved {
                        Label(tr("Збережено", "Saved"), systemImage: "checkmark.circle.fill").foregroundStyle(DS.ok)
                    } else {
                        Text(tr("Немає", "None")).foregroundStyle(DS.secondary)
                    }
                    Button(saved ? tr("Замінити…", "Replace…") : tr("Додати…", "Add…")) {
                        model.keyDraft = ""
                        model.editingKey = account
                    }
                    .smallButton()
                }
            }
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Block {
            Row("Мова інтерфейсу / Interface language") {
                Picker("Interface language", selection: $model.uiLanguage) {
                    Text(tr("Як у системі", "System")).tag(L10n.Choice.system)
                    Text("Українська").tag(L10n.Choice.uk)
                    Text("English").tag(L10n.Choice.en)
                }
                .labelsHidden()
                .fixedSize()
            }
            Switch(tr("Запускати при вході в систему", "Launch at login"), isOn: $model.launchAtLogin)
            Switch(tr("Гарячі клавіші: \(HotKey.recordShortcut) — запис, \(HotKey.markShortcut) — позначити момент (під час запису)",
                      "Shortcuts: \(HotKey.recordShortcut) record, \(HotKey.markShortcut) mark a moment (while recording)"),
                   isOn: $model.hotKey)
            Switch(tr("Перевіряти оновлення на GitHub", "Check GitHub for updates"), isOn: $model.checkUpdates)
            if model.checkUpdates, let reason = model.updateError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DS.warning)
                        .accessibilityHidden(true)
                    Text(tr("Не вдалося перевірити оновлення: \(reason)", "Couldn't check for updates: \(reason)"))
                        .font(DS.font(12))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(tr("Перевірити ще раз", "Check again")) { model.retryUpdateCheck?() }
                        .smallButton()
                }
            }
        }
        Block(tr("Початок роботи", "Getting started")) {
            Button(tr("Пройти налаштування знову…", "Run setup again…")) {
                Prefs.firstRunDone = false
                NotificationCenter.default.post(name: .rozmovaShowFirstRun, object: nil)
            }
            .smallButton()
        }
    }
}

private struct RecordingsSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Block(tr("Де лежать записи", "Where recordings are"), note: tr("""
            Кожен дзвінок — тека «Call_2026-10-11_21-15» з двома файлами тієї ж назви: \
            .mp4 — екран зі звуком, .m4a — аудіо обох сторін. Розшифровки й статистика \
            живуть у програмі («Мої дзвінки»).
            """, """
            Each call is a folder like “Call_2026-10-11_21-15” with two files of the same name: \
            .mp4 is the screen with sound, .m4a is the audio of both sides. Transcripts and \
            statistics live in the app (“My Calls”).
            """)) {
            Row(tr("Тека", "Folder")) {
                Text(model.folderPath).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(DS.secondary)
            }
            HStack {
                Button(tr("Показати у Finder", "Show in Finder")) { model.showRecordings() }.smallButton()
                Button(tr("Змінити…", "Change…")) { model.chooseFolder() }.smallButton()
                Spacer()
                if model.hasLastRecording {
                    Button(tr("Останній запис", "Last Recording")) { model.showLastRecording() }.smallButton()
                }
            }
        }
        Block(tr("Запис екрана", "Screen recording"), note: model.captureSource == CaptureSource.callWindow.rawValue
              ? tr("Знімає вікно Zoom, Meet чи іншої програми дзвінка на будь-якому моніторі: демонстрацію екрана співрозмовника видно завжди. Якщо вікна немає, пишеться головний дисплей.",
                   "Captures the Zoom, Meet or other call window on any monitor, so a shared screen is always visible. Without that window the main display is recorded.")
              : tr("30 кадрів/с, до 1920×1200, зі звуком розмови: до ~1,4 ГБ за годину, статичні слайди — менше.",
                   "30 fps, up to 1920×1200, with call audio: up to ~1.4 GB an hour, less for static slides.")) {
            Switch(tr("Записувати екран", "Record the screen"), isOn: $model.recordScreen)
            Row(tr("Що знімати", "What to capture")) {
                Picker(tr("Що знімати", "What to capture"), selection: $model.captureSource) {
                    Text(tr("Головний дисплей", "Main display")).tag(CaptureSource.mainDisplay.rawValue)
                    ForEach(model.otherDisplays) { display in
                        Text(display.name).tag(display.id)
                    }
                    Text(tr("Вікно програми дзвінка", "Call app's window")).tag(CaptureSource.callWindow.rawValue)
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!model.recordScreen)
            }
        }
        Block(tr("Місце на диску", "Disk space"), note: tr("""
            Окремі доріжки кожного дзвінка. Потрібні лише для «Розшифрувати заново». \
            Відео, аудіо, розшифровки й статистику очищення не чіпає ніколи.
            """, """
            Separate tracks of each call, needed only for “Transcribe Again”. \
            Cleanup never touches video, audio, transcripts or statistics.
            """)) {
            Row(tr("Технічні файли займають", "Technical files use")) {
                Text(model.technicalUsage).foregroundStyle(DS.secondary)
            }
            Row(tr("Видаляти старші за", "Delete older than")) {
                Picker(tr("Видаляти старші за", "Delete older than"), selection: $model.cleanupDays) {
                    Text(tr("1 тиждень", "1 week")).tag(7)
                    Text(tr("2 тижні", "2 weeks")).tag(14)
                    Text(tr("1 місяць", "1 month")).tag(30)
                    Text(tr("Не видаляти", "Never delete")).tag(0)
                }
                .labelsHidden()
                .fixedSize()
            }
            HStack {
                Button(tr("Показати у Finder", "Show in Finder")) { model.showTechnicalFolder() }.smallButton()
                Spacer()
                Button(tr("Очистити зараз", "Clean Up Now")) { model.cleanNow() }.smallButton()
            }
        }
        Block(tr("Розшифровки (.txt) і статистика", "Transcripts (.txt) and statistics")) {
            Row(tr("Зберігаються завжди, кілька КБ на дзвінок.", "Always kept, a few KB per call.")) {
                Button(tr("Показати у Finder", "Show in Finder")) { model.showHistoryFolder() }.smallButton()
            }
        }
    }
}

private struct CallSettings: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var calendar = CalendarEvents.shared

    var body: some View {
        Block {
            Row(tr("Коли починається дзвінок", "When a call starts")) {
                Picker(tr("Коли починається дзвінок", "When a call starts"), selection: $model.autoMode) {
                    Text(tr("Питати віконцем", "Ask with a popup")).tag(AutoMode.ask)
                    Text(tr("Записувати одразу", "Record right away")).tag(AutoMode.auto)
                    Text(tr("Нічого не робити", "Do nothing")).tag(AutoMode.off)
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        Block(tr("Не вважати дзвінком", "Not calls"),
              note: tr("Програми для диктування (Superwhisper, MacWhisper, Wispr Flow…) пропускаються завжди.",
                       "Dictation apps (Superwhisper, MacWhisper, Wispr Flow…) are always skipped.")) {
            if model.ignoredApps.isEmpty {
                Hint(tr("Порожньо. Програма потрапляє сюди кнопкою «Це не дзвінок» у віконці.",
                        "Empty. The “Not a call” button in the popup adds an app here."))
            }
            ForEach(model.ignoredApps, id: \.self) { id in
                Row(Self.name(for: id)) {
                    Button {
                        model.ignoredApps.removeAll { $0 == id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(tr("Прибрати зі списку", "Remove from the list"))
                }
            }
        }
        Block(tr("Календар macOS", "macOS Calendar"), note: tr("""
            Зустрічі видно в «Мої дзвінки» → «Календар», а дзвінок, що йшов під час події, \
            отримує її назву. Онлайн-зустріч — подія з посиланням на Zoom, Meet, Teams чи \
            FaceTime. Rozmova лише читає календар.
            """, """
            Meetings appear in “My Calls” → “Calendar”, and a call made during an event \
            takes its name. An online meeting is an event with a Zoom, Meet, Teams or \
            FaceTime link. Rozmova only reads the calendar.
            """)) {
            if calendar.hasAccess {
                Label(tr("Підключено", "Connected"), systemImage: "checkmark.circle.fill")
                    .font(DS.font(13))
                    .foregroundStyle(DS.ok)
                Switch(tr("Нагадувати за хвилину до онлайн-зустрічі", "Remind me a minute before online meetings"), isOn: $model.remindMeetings)
            } else {
                Button(calendar.canAsk ? tr("Підключити Календар", "Connect Calendar") : tr("Відкрити налаштування приватності", "Open Privacy Settings")) {
                    if calendar.canAsk {
                        Task { await calendar.requestAccess() }
                    } else {
                        calendar.openPrivacySettings()
                    }
                }
                .smallButton()
            }
        }
    }

    private static func name(for bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID
    }
}

private struct SpeechSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Block(note: model.engine == .parakeet
              ? tr("NVIDIA Parakeet на Neural Engine. Модель ~0,6 ГБ качається один раз, далі працює без інтернету.",
                   "NVIDIA Parakeet on the Neural Engine. The ~0.6 GB model downloads once, then works offline.")
              : nil) {
            Row(tr("Рушій", "Engine")) {
                Picker(tr("Рушій", "Engine"), selection: $model.engine) {
                    Text(tr("Parakeet — на Маці, безкоштовно", "Parakeet: on this Mac, free")).tag(SpeechEngine.parakeet)
                    Text(tr("Groq — у хмарі", "Groq: in the cloud")).tag(SpeechEngine.groq)
                }
                .labelsHidden()
                .fixedSize()
            }
            Row(tr("Мова розмов", "Call language")) {
                Picker(tr("Мова розмов", "Call language"), selection: $model.language) {
                    Text("Українська").tag("uk")
                    Text("English").tag("en")
                    Text(tr("Визначати автоматично", "Detect automatically")).tag("auto")
                }
                .labelsHidden()
                .fixedSize()
            }
            if model.language == "auto" {
                Hint(tr("Для розмов українською краще обрати «Українська»: в автоматичному режимі нечітка мова іноді стає англійськими словами.",
                        "For calls in Ukrainian pick “Українська”: in automatic mode unclear speech sometimes turns into English words."))
            }
            Switch(tr("Розрізняти співрозмовників за голосом", "Tell speakers apart by voice"), isOn: $model.splitVoices)
            Hint(tr("«Співрозмовник 1», «Співрозмовник 2»… Це здогадка: схожі голоси можуть злитися. «Я» — завжди точно.",
                    "“Speaker 1”, “Speaker 2”… This is a guess: similar voices can merge. “Me” is always certain."))
        }
        if model.engine == .groq {
            Block("Groq", note: tr("Ключ: console.groq.com → API Keys. Зберігається в Keychain.",
                                   "Key: console.groq.com → API Keys. Stored in Keychain.")) {
                KeyRow(model: model, account: Keychain.groqKey, label: tr("Ключ Groq API", "Groq API key"), prompt: "gsk_…")
                Row(tr("Модель", "Model")) {
                    Picker(tr("Модель", "Model"), selection: $model.groqModel) {
                        Text(tr("whisper-large-v3 (точніша)", "whisper-large-v3 (more accurate)")).tag("whisper-large-v3")
                        Text(tr("whisper-large-v3-turbo (дешевша)", "whisper-large-v3-turbo (cheaper)")).tag("whisper-large-v3-turbo")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }
}

private struct ReportSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Block(note: reportHint) {
            Row(tr("Хто пише звіт", "Report written by")) {
                Picker(tr("Хто пише звіт", "Report written by"), selection: $model.aiProvider) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: model.aiProvider) { model.closeKeyField() }
            }
            // A new field for each provider, so typed text never carries over to another.
            Group {
                if model.aiProvider == .apple {
                    Hint(AppleOnDevice.isReady
                         ? tr("Звіт пишеться на цьому Маці. Нічого не йде в інтернет.",
                              "The report is written on this Mac. Nothing goes to the internet.")
                         : AppleOnDevice.availability.hint)
                    if !AppleOnDevice.isReady, let url = AppleOnDevice.availability.settingsURL {
                        Button(tr("Відкрити System Settings", "Open System Settings")) {
                            NSWorkspace.shared.open(url)
                        }
                        .smallButton()
                    }
                } else {
                    if model.aiProvider == .custom {
                        Row(tr("Адреса (base URL)", "Base URL")) {
                            TextField(tr("Адреса (base URL)", "Base URL"), text: $model.aiBaseURL,
                                      prompt: Text("http://127.0.0.1:11434/v1"))
                                .labelsHidden()
                                .field()
                                .frame(width: 260)
                        }
                    }
                    KeyRow(model: model, account: model.aiProvider.keychainAccount, label: keyLabel, prompt: keyPrompt)
                    Row(tr("Модель", "Model")) {
                        TextField(tr("Модель", "Model"), text: modelName,
                                  prompt: Text(model.aiProvider == .custom ? tr("назва моделі на сервері", "model name on the server")
                                                                          : model.aiProvider.defaultModel))
                            .labelsHidden()
                            .field()
                            .frame(width: 260)
                    }
                }
            }
            .id(model.aiProvider)
            Switch(tr("Аналіз після кожного дзвінка", "Analyze after every call"), isOn: $model.autoAnalysis)
        }
    }

    private var modelName: Binding<String> {
        let provider = model.aiProvider
        return Binding(get: { model.aiModels[provider] ?? "" },
                       set: { model.aiModels[provider] = $0 })
    }

    private var keyLabel: String {
        switch model.aiProvider {
        case .apple: return ""
        case .anthropic: return tr("Ключ Claude API", "Claude API key")
        case .xai: return tr("Ключ xAI API", "xAI API key")
        case .openai: return tr("Ключ OpenAI API", "OpenAI API key")
        case .custom: return tr("Ключ API (якщо потрібен)", "API key (if needed)")
        }
    }

    private var keyPrompt: String {
        switch model.aiProvider {
        case .apple: return ""
        case .anthropic: return "sk-ant-…"
        case .xai: return "xai-…"
        case .openai: return "sk-…"
        case .custom: return ""
        }
    }

    private var reportHint: String {
        if model.aiProvider == .apple {
            var text = tr("Apple Foundation Models читає розшифровку на цьому Маці. Аудіо й текст нікуди не надсилаються.",
                          "Apple Foundation Models reads the transcript on this Mac. Audio and text are not sent anywhere.")
            if let warn = AppleOnDevice.ukrainianWarning(forTranscriptLanguage: Prefs.language) {
                text += " " + warn
            }
            return text
        }
        let common = tr("Модель читає готову розшифровку й пише докладний звіт: усі обговорені питання, домовленості, хто що робить. Звук нікуди не йде, лише текст.",
                        "The model reads the finished transcript and writes a detailed report: every topic, agreements, who does what. Only text is sent, never audio.")
        let details: String
        switch model.aiProvider {
        case .apple:
            details = ""
        case .anthropic:
            details = tr("≈ $0,15–0,30 за годину розмови з типовою моделлю. Ключ: platform.claude.com → API keys.",
                         "About $0.15–0.30 per hour of talk with the default model. Key: platform.claude.com → API keys.")
        case .xai:
            details = tr("Ключ: console.x.ai → API Keys.", "Key: console.x.ai → API Keys.")
        case .openai:
            details = tr("Ключ: platform.openai.com → API keys.", "Key: platform.openai.com → API keys.")
        case .custom:
            details = tr("Підійде будь-який сервер з OpenAI-сумісним chat/completions. Текст піде на вказану адресу; без https — лише для сервера на цьому Маці чи в локальній мережі.",
                         "Any server with an OpenAI-compatible chat/completions works. The text goes to that address; without https only for a server on this Mac or the local network.")
        }
        return "\(common) \(details) " + tr("Ключ зберігається в Keychain.", "The key is stored in Keychain.")
    }
}
