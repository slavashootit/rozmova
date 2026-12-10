import Foundation

/// Who writes the call report. Each cloud provider has its own key in Keychain and its own model.
/// `apple` uses on-device Foundation Models when available (no key).
enum AIProvider: String, CaseIterable, Identifiable {
    case apple, anthropic, xai, openai, custom

    var id: String { rawValue }

    /// Snapshot harness: answer the privacy line without reading Keychain or the local model.
    static var previewCurrent: AIProvider?
    static var previewReady: Bool?

    static var current: AIProvider { previewCurrent ?? Prefs.aiProvider }

    /// Prefer Apple on-device when no cloud key is set up and the local model is ready.
    /// Does not read `Prefs.aiProvider` (used while resolving the unset default).
    static func preferredDefault() -> AIProvider {
        if AppleOnDevice.isReady {
            let cloudReady = [AIProvider.anthropic, .xai, .openai, .custom].contains { $0.isReady }
            if !cloudReady { return .apple }
        }
        return .anthropic
    }

    var title: String {
        switch self {
        case .apple: return tr("На цьому Маці (Apple)", "On this Mac (Apple)")
        case .anthropic: return "Anthropic (Claude)"
        case .xai: return "xAI (Grok)"
        case .openai: return "OpenAI"
        case .custom: return tr("Свій сервер (OpenAI-сумісний)", "Custom (OpenAI-compatible)")
        }
    }

    /// For sentences: "Grok is reading the transcript".
    var name: String {
        switch self {
        case .apple: return tr("Apple на Маці", "Apple on Mac")
        case .anthropic: return "Claude"
        case .xai: return "Grok"
        case .openai: return "OpenAI"
        case .custom: return tr("Свій сервер", "Custom server")
        }
    }

    /// Empty for a custom server: only its owner knows what runs there.
    var defaultModel: String {
        switch self {
        case .apple: return "Apple Foundation Models"
        case .anthropic: return Claude.defaultModel
        case .xai: return "grok-4.7"
        case .openai: return "gpt-6.2-sol"
        case .custom: return ""
        }
    }

    /// The chosen model, or the default one.
    var model: String {
        if self == .apple { return defaultModel }
        return Prefs.aiModel(self) ?? defaultModel
    }

    var keychainAccount: String {
        switch self {
        case .apple: return ""
        case .anthropic: return Keychain.claudeKey
        case .xai: return Keychain.xaiKey
        case .openai: return Keychain.openAIKey
        case .custom: return Keychain.customAIKey
        }
    }

    func apiKey() -> String? {
        if self == .apple { return nil }
        if let key = Keychain.get(keychainAccount), !key.isEmpty { return key }
        return self == .anthropic ? ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] : nil
    }

    /// A key is saved (or given in the environment). Never reads the key itself, so it is safe
    /// to ask from the main thread.
    var hasKey: Bool {
        if self == .apple { return false }
        if Keychain.exists(keychainAccount) { return true }
        return self == .anthropic && ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] != nil
    }

    /// Enough is set up to ask for a report. A custom server may work without a key.
    var isReady: Bool {
        if let previewReady = Self.previewReady { return previewReady }
        switch self {
        case .apple: return AppleOnDevice.isReady
        case .custom: return OpenAICompatible.endpoint(Prefs.aiBaseURL) != nil && !model.isEmpty
        default: return hasKey
        }
    }

    /// What to do when `isReady` is false.
    var setupHint: String {
        switch self {
        case .apple:
            return AppleOnDevice.availability.hint
        case .custom:
            return tr("Вкажи адресу сервера й модель у Налаштуваннях → Розпізнавання, і тут з'явиться докладний звіт про дзвінок: усі питання, домовленості, хто що робить.",
                      "Set the server address and model in Settings → Speech to get a detailed call report here: every topic, agreements, who does what.")
        default:
            return tr("Додай ключ \(name) API в Налаштуваннях → Розпізнавання, і тут з'явиться докладний звіт про дзвінок: усі питання, домовленості, хто що робить.",
                      "Add an API key for \(name) in Settings → Speech to get a detailed call report here: every topic, agreements, who does what.")
        }
    }

    func analyze(transcript: String, participants: String, model: String,
                 importantMoments: String = "") async throws -> AIReport {
        if self == .apple {
            return try await AppleOnDevice.analyze(transcript: transcript, participants: participants,
                                                   importantMoments: importantMoments)
        }
        let user = Claude.userMessage(transcript: transcript, participants: participants,
                                      importantMoments: importantMoments)
        let base: String
        switch self {
        case .apple:
            throw AIError.noSetup
        case .anthropic:
            return try await Claude.analyze(user: user, model: model)
        case .xai: base = "https://api.x.ai/v1"
        case .openai: base = "https://api.openai.com/v1"
        case .custom:
            base = Prefs.aiBaseURL
            guard !base.isEmpty, !model.isEmpty else { throw AIError.noSetup }
        }
        let key = apiKey()
        if self != .custom, key == nil { throw AIError.noKey(name) }
        let service = OpenAICompatible.Service(name: name, baseURL: base, key: key, model: model,
                                               includeUsage: self != .custom)
        return try await OpenAICompatible.complete(service, system: tr(Claude.systemPrompt, Claude.englishSystemPrompt),
                                                   user: user)
    }

    /// Estimated only where the price is known: the default Claude model.
    func cost(of report: AIReport, model: String) -> Double? {
        self == .anthropic && model == Claude.defaultModel ? Claude.cost(report) : nil
    }
}
