import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Retrieval-first "Ask your calls": score passages, then optionally ask the configured provider.
enum AskCalls {
    struct Hit: Identifiable, Equatable {
        var id: String { "\(callID)|\(start)|\(text.prefix(40))" }
        var callID: String
        var callTitle: String
        var start: Double
        var speaker: String
        var text: String
        var score: Double
    }

    struct Answer: Equatable {
        var text: String
        var hits: [Hit]
        /// True when a model wrote `text`; false when only retrieval is shown.
        var fromModel: Bool
    }

    /// Keyword + name + recency scoring over call transcripts.
    static func retrieve(query: String, calls: [CallRecord], limit: Int = 12) -> [Hit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let tokens = tokenize(needle)
        guard !tokens.isEmpty else { return [] }
        var hits: [Hit] = []
        let now = Date()
        for call in calls {
            let ageDays = max(0, now.timeIntervalSince(call.meta.started) / 86_400)
            let recency = max(0, 30 - ageDays) / 30
            let titleBoost = tokens.contains(where: { call.title.lowercased().contains($0) }) ? 1.5 : 0
            for turn in call.turns {
                let hay = (call.name(of: turn.speaker) + " " + turn.text).lowercased()
                var score = 0.0
                for token in tokens {
                    if hay.contains(token) { score += 1 }
                    if call.name(of: turn.speaker).lowercased().contains(token) { score += 0.75 }
                }
                if score <= 0 { continue }
                score += recency + titleBoost
                hits.append(Hit(callID: call.id, callTitle: call.title, start: turn.start,
                                speaker: call.name(of: turn.speaker), text: turn.text, score: score))
            }
        }
        hits.sort { $0.score > $1.score }
        return Array(hits.prefix(limit))
    }

    static func tokenize(_ query: String) -> [String] {
        query.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 2 }
    }

    static func privacyLine(provider: AIProvider) -> String {
        if provider == .apple, provider.isReady {
            return tr("З локальною моделлю Apple нічого не залишає цей Мак.",
                      "With the local Apple model nothing leaves this Mac.")
        }
        if provider.isReady {
            return tr("У хмару \(provider.name) підуть лише відібрані уривки, не весь архів.",
                      "Only the selected passages are sent to \(provider.name), not your whole archive.")
        }
        return tr("Поки немає налаштованої моделі — показую лише знайдені уривки. Додай ключ або Apple у Налаштуваннях, щоб отримати відповідь.",
                  "No model is set up yet — showing matching passages only. Add a key or Apple in Settings to get an answer.")
    }

    static func answer(query: String, calls: [CallRecord], provider: AIProvider = .current) async -> Answer {
        let hits = retrieve(query: query, calls: calls)
        guard provider.isReady, !hits.isEmpty else {
            return Answer(text: "", hits: hits, fromModel: false)
        }
        let packed = provider == .apple ? AppleOnDevice.fitPassages(hits) : Array(hits.prefix(8))
        let context = packed.map { hit in
            "[\(hit.callTitle) @ \(Timecode.string(hit.start))] \(hit.speaker): \(hit.text)"
        }.joined(separator: "\n")
        let prompt = tr("""
            Питання користувача: \(query)

            Уривки з дзвінків:
            \(context)

            Відповідь коротко українською. Для кожної важливої тези згадай джерело (назва дзвінка й час).
            Не вигадуй фактів поза уривками.
            """, """
            User question: \(query)

            Passages from calls:
            \(context)

            Answer briefly in English. Cite the call title and timecode for each important claim.
            Do not invent facts beyond the passages.
            """)
        do {
            let text = try await askModel(provider: provider, prompt: prompt)
            return Answer(text: text, hits: packed, fromModel: true)
        } catch {
            Log.info("AskCalls model failed: \(error.localizedDescription)")
            #if canImport(FoundationModels)
            if provider == .apple, AppleOnDevice.isContextOverflow(error) {
                return Answer(text: AppleOnDeviceError.contextOverflow.localizedDescription,
                              hits: packed, fromModel: false)
            }
            #endif
            return Answer(text: tr("Не вдалося отримати відповідь моделі: \(error.localizedDescription)",
                                   "Couldn't get a model answer: \(error.localizedDescription)"),
                          hits: packed, fromModel: false)
        }
    }

    private static func askModel(provider: AIProvider, prompt: String) async throws -> String {
        switch provider {
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26, *) {
                return try await LanguageModelSession().respond(to: prompt).content
            }
            #endif
            throw AIError.noSetup
        case .anthropic:
            return try await Claude.complete(user: prompt,
                                             system: "Answer from the passages only. Cite sources.",
                                             model: provider.model).text
        case .xai, .openai, .custom:
            let base: String
            switch provider {
            case .xai: base = "https://api.x.ai/v1"
            case .openai: base = "https://api.openai.com/v1"
            case .custom: base = Prefs.aiBaseURL
            default: base = ""
            }
            let service = OpenAICompatible.Service(name: provider.name, baseURL: base, key: provider.apiKey(),
                                                   model: provider.model, includeUsage: provider != .custom)
            return try await OpenAICompatible.complete(service,
                                                       system: "Answer from the passages only. Cite sources.",
                                                       user: prompt).text
        }
    }
}
