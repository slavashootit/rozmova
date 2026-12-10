import Foundation

/// Who writes the call report. Each provider has its own key in Keychain and its own model.
enum AIProvider: String, CaseIterable, Identifiable {
    case anthropic, xai, openai, custom

    var id: String { rawValue }

    static var current: AIProvider { Prefs.aiProvider }

    var title: String {
        switch self {
        case .anthropic: return "Anthropic (Claude)"
        case .xai: return "xAI (Grok)"
        case .openai: return "OpenAI"
        case .custom: return tr("Свій сервер (OpenAI-сумісний)", "Custom (OpenAI-compatible)")
        }
    }

    /// For sentences: "Grok is reading the transcript".
    var name: String {
        switch self {
        case .anthropic: return "Claude"
        case .xai: return "Grok"
        case .openai: return "OpenAI"
        case .custom: return tr("Свій сервер", "Custom server")
        }
    }

    /// Empty for a custom server: only its owner knows what runs there.
    var defaultModel: String {
        switch self {
        case .anthropic: return Claude.defaultModel
        case .xai: return "grok-4.7"
        case .openai: return "gpt-6.2-sol"
        case .custom: return ""
        }
    }

    /// The chosen model, or the default one.
    var model: String { Prefs.aiModel(self) ?? defaultModel }

    var keychainAccount: String {
        switch self {
        case .anthropic: return Keychain.claudeKey
        case .xai: return Keychain.xaiKey
        case .openai: return Keychain.openAIKey
        case .custom: return Keychain.customAIKey
        }
    }

    func apiKey() -> String? {
        if let key = Keychain.get(keychainAccount), !key.isEmpty { return key }
        return self == .anthropic ? ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] : nil
    }

    /// Enough is set up to ask for a report. A custom server may work without a key.
    var isReady: Bool {
        if self == .custom { return OpenAICompatible.endpoint(Prefs.aiBaseURL) != nil && !model.isEmpty }
        return apiKey() != nil
    }

    /// What to do when `isReady` is false.
    var setupHint: String {
        if self == .custom {
            return tr("Вкажи адресу сервера й модель у Налаштуваннях → Розпізнавання, і тут з'явиться докладний звіт про дзвінок: усі питання, домовленості, хто що робить.",
                      "Set the server address and model in Settings → Speech to get a detailed call report here: every topic, agreements, who does what.")
        }
        return tr("Додай ключ \(name) API в Налаштуваннях → Розпізнавання, і тут з'явиться докладний звіт про дзвінок: усі питання, домовленості, хто що робить.",
                  "Add an API key for \(name) in Settings → Speech to get a detailed call report here: every topic, agreements, who does what.")
    }

    func analyze(transcript: String, participants: String, model: String,
                 importantMoments: String = "") async throws -> AIReport {
        let user = Claude.userMessage(transcript: transcript, participants: participants,
                                      importantMoments: importantMoments)
        let base: String
        switch self {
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
