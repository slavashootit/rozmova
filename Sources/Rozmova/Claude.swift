import Foundation

/// The call report: Claude reads the finished transcript and writes a detailed follow-up,
/// every question that came up, decisions, who does what. Saved as analysis.md next to the
/// transcript. Needs a Claude API key (platform.claude.com → API keys); the transcript is sent
/// to Anthropic, the audio never is.
enum Claude {
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let model = "claude-opus-5-5"

    static func apiKey() -> String? {
        if let key = Keychain.get(Keychain.claudeKey), !key.isEmpty { return key }
        return ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]
    }

    struct Report {
        let text: String
        let inputTokens: Int
        let outputTokens: Int
        /// The answer hit the length limit; the tail is missing.
        let truncated: Bool
    }

    static func analyze(transcript: String, participants: String) async throws -> Report {
        guard let key = apiKey() else { throw ClaudeError.noKey }
        let user = """
        Учасники: \(participants)

        <transcript>
        \(transcript)
        </transcript>

        Напиши звіт про цей дзвінок за правилами.
        """
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 64000,
            "stream": true,
            "output_config": ["effort": "high"],
            // A policy decline on one model is retried on another inside the same call.
            "fallbacks": "default",
            "system": systemPrompt,
            "messages": [["role": "user", "content": user]],
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        // Idle time between streamed bytes; the model may think for a while before writing.
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        for attempt in 1...4 {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 {
                var data = Data()
                for try await byte in bytes { data.append(byte) }
                // Overloaded (529), rate limit (429), hiccups (5xx): wait and retry.
                if (status == 429 || status >= 500), attempt < 4 {
                    let wait = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after")
                        .flatMap { Double($0) } ?? Double(attempt * 15)
                    Log.info("Claude \(status), retrying in \(Int(wait)) s")
                    try await Task.sleep(nanoseconds: UInt64(min(wait, 120) * 1_000_000_000))
                    continue
                }
                throw ClaudeError.api(status, errorMessage(data))
            }
            return try await read(bytes)
        }
        throw ClaudeError.api(529, "сервіс перевантажений, спробуй пізніше")
    }

    /// Server-sent events: text deltas make the report; message_delta carries the stop reason.
    private static func read(_ bytes: URLSession.AsyncBytes) async throws -> Report {
        var text = ""
        var input = 0
        var output = 0
        var stop = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                  let type = json["type"] as? String else { continue }
            switch type {
            case "message_start":
                let usage = (json["message"] as? [String: Any])?["usage"] as? [String: Any]
                input = usage?["input_tokens"] as? Int ?? 0
            case "content_block_delta":
                let delta = json["delta"] as? [String: Any]
                if delta?["type"] as? String == "text_delta", let piece = delta?["text"] as? String {
                    text += piece
                }
            case "message_delta":
                if let reason = (json["delta"] as? [String: Any])?["stop_reason"] as? String {
                    stop = reason
                }
                if let usage = json["usage"] as? [String: Any], let out = usage["output_tokens"] as? Int {
                    output = out
                }
            case "error":
                let error = json["error"] as? [String: Any]
                throw ClaudeError.api(0, error?["message"] as? String ?? "помилка під час відповіді")
            default:
                break
            }
        }
        if stop == "refusal" { throw ClaudeError.refused }
        let report = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !report.isEmpty else { throw ClaudeError.api(0, "порожня відповідь") }
        return Report(text: report, inputTokens: input, outputTokens: output, truncated: stop == "max_tokens")
    }

    private static func errorMessage(_ data: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String
            ?? String(decoding: data.prefix(300), as: UTF8.self)
    }

    /// Price of Claude Opus 5.5: $4 per million input tokens, $20 per million output.
    static func cost(_ report: Report) -> Double {
        Double(report.inputTokens) * 4 / 1_000_000 + Double(report.outputTokens) * 20 / 1_000_000
    }

    static let systemPrompt = """
    Ти пишеш звіт після робочого дзвінка для людини, яка вела цю розмову («Я» в розшифровці). \
    Звіт замінює читання повної розшифровки: коротший за неї, але з нього має бути видно КОЖНЕ \
    питання, яке обговорили, навіть дрібне чи побіжне. Пропущене питання — найгірша помилка; \
    зайвий пункт — дрібниця.

    Про розшифровку. Її зробила автоматична модель розпізнавання мови, тому в ній бувають \
    помилки: слова, почуті не так, російське написання замість українського, назви й бренди \
    кирилицею, обірвані фрази. Подекуди українська мова розпізнана як англійські слова без \
    сенсу. Відновлюй зміст з контексту, але не вигадуй: що не вдається зрозуміти, познач \
    «(нерозбірливо)» і внеси в окремий розділ наприкінці. «Я» — завжди автор звіту. Імена \
    співрозмовників бери з розшифровки; «Співрозмовник 1, 2…» — голоси без імені.

    Формат — Markdown, українською, жива мова без канцеляриту. Таблиць не використовуй, лише \
    заголовки, абзаци й списки. Таймкоди пиши як у розшифровці: [00:12:34].

    # Коротко
    3–5 речень: про що дзвінок, чим закінчився, що найважливіше далі.

    # Учасники
    Хто був і в якій ролі, якщо це видно з розмови.

    # Що обговорили
    Кожне питання — окремий підрозділ у тому порядку, як воно звучало:
    ## N. Назва питання [таймкод початку]
    - що обговорювали й чому це питання виникло;
    - позиції сторін: хто що запропонував, заперечив, запитав;
    - усі конкретні дані: цифри, ціни, суми, обсяги, дати, терміни, назви, адреси, контакти, \
    посилання — точно так, як їх назвали;
    - підсумок: вирішили (що саме) / не вирішили / відклали.
    Якщо до питання поверталися пізніше, згадай це в тому ж підрозділі з таймкодом.

    # Домовленості й рішення
    Список усього, про що домовились.

    # Хто що робить
    Список: **хто** — що саме — до коли (якщо термін не назвали, так і напиши). Окремо дії «Я» \
    і дії співрозмовників.

    # Відкриті питання
    Що лишилось без відповіді, що треба уточнити, про що забули домовитись.

    # Цифри, дати й контакти
    Зведений список усіх конкретних даних із дзвінка.

    # Сумнівні місця розшифровки
    Таймкод, що там почуто, і твоє найімовірніше прочитання. Якщо таких місць нема, напиши \
    «Немає».

    Не додавай порад, оцінок і висновків, яких не було в розмові. Не пиши вступу чи прощання \
    поза цими розділами.
    """
}

enum ClaudeError: LocalizedError {
    case noKey
    case refused
    case api(Int, String)

    var errorDescription: String? {
        switch self {
        case .noKey: return "Немає ключа Claude API (Налаштування → Розшифровка)."
        case .refused: return "Claude відмовився аналізувати цей запис."
        case .api(let status, let message):
            switch status {
            case 401: return "Ключ Claude API не підходить: \(message)"
            case 0: return "Claude: \(message)"
            default: return "Claude \(status): \(message)"
            }
        }
    }
}

/// Which calls are being analyzed right now, and the last error per call, for the dashboard.
@MainActor
final class Analyst: ObservableObject {
    static let shared = Analyst()

    @Published private(set) var running: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    /// Bumped after each finished report, so open views re-read the file.
    @Published private(set) var version = 0

    static func file(_ layout: Layout) -> URL {
        layout.history.appendingPathComponent("analysis.md")
    }

    static func load(_ layout: Layout) -> String? {
        try? String(contentsOf: file(layout), encoding: .utf8)
    }

    /// Analyzes the call's current transcript; returns the report file, or nil on failure.
    @discardableResult
    func run(_ layout: Layout) async -> URL? {
        let id = layout.name
        guard !running.contains(id) else { return nil }
        running.insert(id)
        errors[id] = nil
        defer { running.remove(id) }
        do {
            let transcript = try String(contentsOf: layout.transcript, encoding: .utf8)
            let meta = try? SessionMeta.load(from: layout)
            let report = try await Claude.analyze(transcript: transcript,
                                                  participants: Self.participants(meta, layout: layout))
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            var footer = "\n\n---\n_Аналіз: \(Claude.model), \(formatter.string(from: Date())), " +
                String(format: "≈ $%.2f", Claude.cost(report)) + "_"
            if report.truncated {
                footer = "\n\n_Звіт обірвано на ліміті довжини._" + footer
            }
            let file = Self.file(layout)
            try (report.text + footer + "\n").write(to: file, atomically: true, encoding: .utf8)
            Log.info("Analysis \(id): \(report.inputTokens) in, \(report.outputTokens) out")
            version += 1
            return file
        } catch {
            errors[id] = error.localizedDescription
            Log.info("Analysis \(id) failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func participants(_ meta: SessionMeta?, layout: Layout) -> String {
        let labels = Set(SegmentsFile.load(layout).map(\.speaker))
        let names = meta?.speakerNames ?? [:]
        var list = labels.sorted().map { label -> String in
            if let name = names[label], !name.isEmpty, name != label { return "\(name) (\(label))" }
            return label
        }
        if let attendees = meta?.event?.attendees, !attendees.isEmpty {
            list.append("запрошені в календарі: " + attendees.joined(separator: ", "))
        }
        if let title = meta?.displayTitle { list.append("дзвінок: \(title)") }
        return list.isEmpty ? "невідомо" : list.joined(separator: "; ")
    }
}
