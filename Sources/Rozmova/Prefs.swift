import CoreGraphics
import Foundation

/// What to do when a call starts.
enum AutoMode: String {
    case ask    // floating prompt with a "Record" button
    case auto   // start right away (known call apps only; unknown ones still ask)
    case off
}

/// Who turns speech into text.
enum SpeechEngine: String {
    case parakeet   // NVIDIA Parakeet on this Mac, free
    case groq       // Groq cloud API, needs a key
}

/// What the screen recording shows.
enum CaptureSource: Equatable {
    case mainDisplay
    case display(CGDirectDisplayID)
    /// The call app's largest window, on whichever display it is.
    case callWindow

    var rawValue: String {
        switch self {
        case .mainDisplay: return "main"
        case .display(let id): return "display:\(id)"
        case .callWindow: return "window"
        }
    }

    init(rawValue: String) {
        if rawValue == "window" {
            self = .callWindow
        } else if rawValue.hasPrefix("display:"), let id = UInt32(rawValue.dropFirst("display:".count)) {
            self = .display(id)
        } else {
            self = .mainDisplay
        }
    }
}

enum Prefs {
    private static let defaults = UserDefaults.standard

    static var autoMode: AutoMode {
        get { AutoMode(rawValue: defaults.string(forKey: "autoMode") ?? "") ?? .ask }
        set { defaults.set(newValue.rawValue, forKey: "autoMode") }
    }

    static var recordScreen: Bool {
        get { defaults.object(forKey: "recordScreen") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "recordScreen") }
    }

    /// Language code: "uk", "en" or "auto".
    static var language: String {
        get { defaults.string(forKey: "language") ?? defaults.string(forKey: "languageDefault") ?? "uk" }
        set { defaults.set(newValue, forKey: "language") }
    }

    /// Decides once, on the first launch, what `language` means until the user picks one:
    /// a fresh install with an English interface detects the language, anyone who already used
    /// the app keeps Ukrainian. Call before anything is written to the app folder.
    static func settleLanguageDefault() {
        guard defaults.object(forKey: "languageDefault") == nil else { return }
        let used = ["lastRecording", "recordingsFolder", "autoMode", "engine", "period", "announcedVersion"]
            .contains { defaults.object(forKey: $0) != nil }
            || ["History", "Raw", "People", "Calls"].contains {
                FileManager.default.fileExists(atPath: appFolder.appendingPathComponent($0).path)
            }
        defaults.set(!used && L10n.isEnglish ? "auto" : "uk", forKey: "languageDefault")
    }

    /// Bundle IDs the user marked as "not a call" (dictation apps and the like).
    static var ignoredApps: [String] {
        get { defaults.stringArray(forKey: "ignoredApps") ?? [] }
        set { defaults.set(newValue, forKey: "ignoredApps") }
    }

    static var recordingsFolder: URL {
        get {
            if let path = defaults.string(forKey: "recordingsFolder") {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            return documents.appendingPathComponent("Calls", isDirectory: true)
        }
        set { defaults.set(newValue.path, forKey: "recordingsFolder") }
    }

    /// Folder of the latest recording, for "Останній запис" in the menu.
    static var lastRecording: URL? {
        get { defaults.string(forKey: "lastRecording").map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { defaults.set(newValue?.path, forKey: "lastRecording") }
    }

    /// For development and the screenshots on the site: `ROZMOVA_HOME=/some/folder` makes the app
    /// read and write everything there (History, Raw, People) instead of your real data, and
    /// show the meetings from demo-events.json instead of the macOS Calendar.
    static var demoHome: URL? {
        ProcessInfo.processInfo.environment["ROZMOVA_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static var isDemo: Bool { demoHome != nil }

    static var appFolder: URL {
        if let demoHome { return demoHome }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Rozmova", isDirectory: true)
    }

    /// Separate tracks and the silent screen video, one folder per call; cleaned after a while.
    static var rawFolder: URL { appFolder.appendingPathComponent("Raw", isDirectory: true) }

    /// Transcripts, meta and segments, one folder per call; kept forever (a few KB each).
    static var historyFolder: URL { appFolder.appendingPathComponent("History", isDirectory: true) }

    /// The overview period picked last; "all" by default, so old calls never look lost.
    static var period: String {
        get { defaults.string(forKey: "period") ?? "all" }
        set { defaults.set(newValue, forKey: "period") }
    }

    /// Raw files older than this are deleted; 0 keeps them forever.
    static var cleanupDays: Int {
        get { defaults.object(forKey: "cleanupDays") as? Int ?? 14 }
        set { defaults.set(newValue, forKey: "cleanupDays") }
    }

    /// Split the other side into Співрозмовник 1, 2… by voice.
    static var splitVoices: Bool {
        get { defaults.object(forKey: "splitVoices") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "splitVoices") }
    }

    static var engine: SpeechEngine {
        get { SpeechEngine(rawValue: defaults.string(forKey: "engine") ?? "") ?? .parakeet }
        set { defaults.set(newValue.rawValue, forKey: "engine") }
    }

    static var captureSource: CaptureSource {
        get { CaptureSource(rawValue: defaults.string(forKey: "captureSource") ?? "") }
        set { defaults.set(newValue.rawValue, forKey: "captureSource") }
    }

    /// ⌃⌥R starts or stops a recording from anywhere.
    static var hotKey: Bool {
        get { defaults.object(forKey: "hotKey") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "hotKey") }
    }

    /// A notification a minute before an online meeting from Calendar.
    static var remindMeetings: Bool {
        get { defaults.object(forKey: "remindMeetings") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "remindMeetings") }
    }

    /// Look for a newer release on GitHub once a day.
    static var checkUpdates: Bool {
        get { defaults.object(forKey: "checkUpdates") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "checkUpdates") }
    }

    /// The newest version already announced, so each one is announced once.
    static var announcedVersion: String? {
        get { defaults.string(forKey: "announcedVersion") }
        set { defaults.set(newValue, forKey: "announcedVersion") }
    }

    /// Who writes the call report. Unset once → persist preferred default so SwiftUI redraws
    /// never re-hit Keychain / Foundation Models on every body evaluation.
    static var aiProvider: AIProvider {
        get {
            if let raw = defaults.string(forKey: "aiProvider"), let value = AIProvider(rawValue: raw) {
                return value
            }
            let chosen: AIProvider = AIProvider.preferredDefault() == .apple ? .apple : .anthropic
            defaults.set(chosen.rawValue, forKey: "aiProvider")
            return chosen
        }
        set { defaults.set(newValue.rawValue, forKey: "aiProvider") }
    }

    /// The model typed in for a provider; nil means its default.
    static func aiModel(_ provider: AIProvider) -> String? {
        let model = defaults.string(forKey: "aiModel.\(provider.rawValue)")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return model?.isEmpty == false ? model : nil
    }

    static func setAIModel(_ model: String, for provider: AIProvider) {
        defaults.set(model, forKey: "aiModel.\(provider.rawValue)")
    }

    /// Base URL of the custom OpenAI-compatible server, e.g. http://127.0.0.1:11434/v1.
    static var aiBaseURL: String {
        get { defaults.string(forKey: "aiBaseURL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        set { defaults.set(newValue, forKey: "aiBaseURL") }
    }

    /// After each transcript, the chosen provider writes the call report (when it is set up).
    static var autoAnalysis: Bool {
        get { defaults.object(forKey: "autoAnalysis") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoAnalysis") }
    }

    /// Groq model: whisper-large-v3 (more accurate) or whisper-large-v3-turbo (cheaper).
    static var groqModel: String {
        get { defaults.string(forKey: "groqModel") ?? "whisper-large-v3" }
        set { defaults.set(newValue, forKey: "groqModel") }
    }
}
