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
        /// From the written report of the call, not a replica: it has no moment in the recording.
        var isReport = false

        /// "Call · 00:12:03", or "Call · report".
        var source: String {
            "\(callTitle) · " + (isReport ? tr("звіт", "report") : Timecode.string(start))
        }
    }

    struct Answer: Equatable {
        var text: String
        var hits: [Hit]
        /// True when a model wrote `text`; false when only retrieval is shown.
        var fromModel: Bool
    }

    /// The question already on screen, so a follow-up is not asked from nothing.
    struct Earlier: Equatable {
        var question: String
        var answer: String
    }

    /// Keyword + name + recency scoring over call transcripts.
    static func retrieve(query: String, calls: [CallRecord], limit: Int = 12) -> [Hit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let tokens = tokenize(needle)
        guard !tokens.isEmpty else { return [] }
        var hits: [Hit] = []
        var reports: [Hit] = []
        let now = Date()
        for call in calls {
            let ageDays = max(0, now.timeIntervalSince(call.meta.started) / 86_400)
            let recency = max(0, 30 - ageDays) / 30
            let titleBoost = tokens.contains(where: { call.title.lowercased().contains($0) }) ? 1.5 : 0
            // The written report names the topic of a call in words nobody said out loud.
            let reportURL = call.layout.history.appendingPathComponent("analysis.md")
            if let report = try? String(contentsOf: reportURL, encoding: .utf8) {
                // Plain text: headings and emphasis marks are noise in a snippet.
                let head = String(report.prefix(700))
                    .replacingOccurrences(of: "**", with: "")
                    .replacingOccurrences(of: "#", with: "")
                    .split(whereSeparator: \.isNewline)
                    .joined(separator: " ")
                    .trimmingCharacters(in: .whitespaces)
                let hay = head.lowercased()
                let matched = tokens.filter { hay.contains($0) }.count
                if matched > 0 {
                    reports.append(Hit(callID: call.id, callTitle: call.title, start: 0,
                                       speaker: tr("Звіт", "Report"), text: head,
                                       score: Double(matched) * 1.5 + recency + titleBoost, isReport: true))
                }
            }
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
        reports.sort { $0.score > $1.score }
        // The best reports first, then what was actually said.
        let top = Array(reports.prefix(3))
        return top + Array(hits.prefix(max(0, limit - top.count)))
    }

    /// Words that match nearly every replica and drown the meaningful ones.
    private static let stopWords: Set<String> = [
        "що", "як", "ми", "ти", "він", "вона", "вони", "на", "по", "до", "за", "із", "зі", "та", "чи", "це", "то",
        "не", "про", "для", "коли", "де", "хто", "був", "була", "були", "мені", "нам", "мої", "своїх",
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "we", "you", "what", "who", "when", "where",
        "did", "do", "does", "is", "are", "was", "were", "about", "my", "our", "with", "for"
    ]

    /// Meaningful words of the question, cut to a stem so Ukrainian endings still match.
    static func tokenize(_ query: String) -> [String] {
        query.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && !stopWords.contains($0) }
            .map { word in
                word.count >= 7 ? String(word.dropLast(3)) : word.count >= 5 ? String(word.dropLast(2)) : word
            }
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

    /// `[1]` plus title, time and speaker. The number is what the model is asked to cite.
    static func numberedPassages(_ hits: [Hit]) -> String {
        hits.enumerated().map { index, hit in
            let when = hit.isReport ? tr("звіт", "report") : Timecode.string(hit.start)
            return "[\(index + 1)] \(hit.callTitle) · \(when) · \(hit.speaker): \(hit.text)"
        }.joined(separator: "\n")
    }

    static func prompt(query: String, hits: [Hit], earlier: Earlier? = nil) -> String {
        let passages = numberedPassages(hits)
        let prior: String
        if let earlier {
            let clipped = earlier.answer.count > 700 ? String(earlier.answer.prefix(700)) + "…" : earlier.answer
            prior = tr("""
            Попереднє питання: \(earlier.question)
            Попередня відповідь, коротко: \(clipped)
            Номери [1] і [2] нижче стосуються лише цих уривків, не попередньої відповіді.

            """, """
            Previous question: \(earlier.question)
            Previous answer, shortened: \(clipped)
            Numbers such as [1] and [2] below refer only to these passages, not to the previous answer.

            """)
        } else {
            prior = ""
        }
        return tr("""
        \(prior)Питання: \(query)

        Уривки:
        \(passages)

        Відповідай стисло українською. Після тези, що спирається на уривок, постав його номер: [1]. Кілька уривків підряд: [1][2]. Назву дзвінка в тексті не пиши. Нічого поза уривками не вигадуй.
        """, """
        \(prior)Question: \(query)

        Passages:
        \(passages)

        Answer briefly in English. After a claim that rests on a passage, put its number: [1]. Several passages in a row: [1][2]. Do not write the call title in the answer. Do not invent anything beyond the passages.
        """)
    }

    static func answer(query: String, calls: [CallRecord], provider: AIProvider = .current, earlier: Earlier? = nil) async -> Answer {
        let hits = retrieve(query: query, calls: calls)
        guard provider.isReady, !hits.isEmpty else {
            return Answer(text: "", hits: hits, fromModel: false)
        }
        let packed = provider == .apple ? AppleOnDevice.fitPassages(hits) : Array(hits.prefix(8))
        let prompt = prompt(query: query, hits: packed, earlier: earlier)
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
                                             system: "Answer only from the numbered passages. Cite them as [1]. Do not repeat call titles.",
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
                                                       system: "Answer only from the numbered passages. Cite them as [1]. Do not repeat call titles.",
                                                       user: prompt).text
        }
    }
}
