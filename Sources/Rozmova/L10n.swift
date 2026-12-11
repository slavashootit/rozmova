import Foundation

/// The interface language. Not to be confused with `Prefs.language`, the language of the calls.
/// Every string is written in place in both languages: `tr("Українською", "English")`.
/// No string catalogs: the app is built with plain `swift build`.
enum L10n {
    enum Choice: String {
        case system, uk, en
    }

    static var choice: Choice {
        get { Choice(rawValue: UserDefaults.standard.string(forKey: "uiLanguage") ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "uiLanguage") }
    }

    /// Snapshot harness only. When set, `tr()` follows this and UserDefaults is left alone.
    static var previewLanguage: Choice?

    static var isEnglish: Bool {
        switch previewLanguage ?? choice {
        case .uk: return false
        case .en: return true
        case .system:
            // The macOS list, not the app's own: the first preferred language decides.
            let first = (UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages)
                .first ?? "en"
            let code = first.prefix { $0 != "-" && $0 != "_" }.lowercased()
            return code != "uk" && code != "ru"
        }
    }

    static var locale: Locale { Locale(identifier: isEnglish ? "en_US" : "uk_UA") }
}

func tr(_ uk: String, _ en: String) -> String {
    L10n.isEnglish ? en : uk
}

/// "1 call", "5 calls": English only, the Ukrainian forms are chosen where they are used.
func plural(_ count: Int, _ word: String) -> String {
    "\(count) \(word)\(count == 1 ? "" : "s")"
}

/// Some values are saved in Ukrainian and compared in code (speaker labels, the name of a
/// manual recording). They stay as stored and are translated only when shown or exported.
enum Labels {
    static func speaker(_ stored: String) -> String {
        guard L10n.isEnglish else { return stored }
        if stored == Transcriber.me { return "Me" }
        if stored == Transcriber.them { return "Speaker" }
        let prefix = Transcriber.them + " "
        if stored.hasPrefix(prefix), let number = Int(stored.dropFirst(prefix.count)) {
            return "Speaker \(number)"
        }
        return stored
    }

    /// `SessionMeta.app` of a recording started by hand, with no call app.
    static let manualApp = "Запис"
    /// The title of a calendar event that has none.
    static let untitledEvent = "Без назви"

    static func app(_ stored: String) -> String {
        stored == manualApp ? tr(manualApp, "Recording") : stored
    }

    static func eventTitle(_ stored: String) -> String {
        stored == untitledEvent ? tr(untitledEvent, "Untitled") : stored
    }
}

extension Notification.Name {
    /// Posted by the settings window when the interface language is changed.
    static let rozmovaLanguageChanged = Notification.Name("RozmovaLanguageChanged")
}
