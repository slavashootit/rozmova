import Foundation

/// The call report: a language model reads the finished transcript and writes a detailed
/// follow-up, every question that came up, decisions, who does what. Saved as analysis.md next to
/// the transcript; the transcript is sent to the chosen provider, the audio never is.
/// This is the Anthropic client (key: platform.claude.com → API keys) and the shared prompts.
enum Claude {
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let defaultModel = "claude-opus-5-5"

    static func userMessage(transcript: String, participants: String, importantMoments: String = "") -> String {
        // Head + optional moments + tail: with empty moments the text matches the pre-bookmark
        // prompt (blank line before «Напиши звіт…» / “Write the report…”).
        // Head ends with a newline after </transcript>; tail starts with another → blank line
        // before «Напиши звіт…» when moments are empty (byte-identical to the pre-bookmark prompt).
        let head = tr("""
        Учасники: \(participants)

        <transcript>
        \(transcript)
        </transcript>

        """, """
        Participants: \(participants)

        <transcript>
        \(transcript)
        </transcript>

        """)
        let tail = tr("""

        Напиши звіт про цей дзвінок за правилами.
        """, """

        Write the report on this call following the rules. Write it in English.
        """)
        if importantMoments.isEmpty {
            return head + tail
        }
        return head + importantMoments + tail
    }

    /// Lightweight completion with a custom system prompt (e.g. JSON task extraction).
    static func complete(user: String, system: String, model: String, maxTokens: Int = 4096) async throws -> AIReport {
        try await analyze(user: user, model: model, system: system, maxTokens: maxTokens, useReportDefaults: false)
    }

    static func analyze(user: String, model: String) async throws -> AIReport {
        try await analyze(user: user, model: model, system: tr(systemPrompt, englishSystemPrompt),
                          maxTokens: 64000, useReportDefaults: true)
    }

    private static func analyze(user: String, model: String, system: String,
                                maxTokens: Int, useReportDefaults: Bool) async throws -> AIReport {
        guard let key = AIProvider.anthropic.apiKey() else { throw ClaudeError.noKey }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "system": system,
            "messages": [["role": "user", "content": user]],
        ]
        // A model typed in by hand may reject these, so they go with the default one only.
        let isDefault = useReportDefaults && model == defaultModel
        if isDefault {
            body["output_config"] = ["effort": "high"]
            // A policy decline on one model is retried on another inside the same call.
            body["fallbacks"] = "default"
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        // Idle time between streamed bytes; the model may think for a while before writing.
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if isDefault {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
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
            return try await read(bytes, model: model)
        }
        throw ClaudeError.api(529, tr("сервіс перевантажений, спробуй пізніше", "the service is overloaded, try again later"))
    }

    /// Server-sent events: text deltas make the report; message_delta carries the stop reason.
    private static func read(_ bytes: URLSession.AsyncBytes, model requested: String) async throws -> AIReport {
        var model = requested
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
                let message = json["message"] as? [String: Any]
                model = message?["model"] as? String ?? model
                let usage = message?["usage"] as? [String: Any]
                input = usage?["input_tokens"] as? Int ?? 0
            case "content_block_start":
                // A fallback in the middle of the answer: another model takes over.
                let block = json["content_block"] as? [String: Any]
                if block?["type"] as? String == "fallback",
                   let next = (block?["to"] as? [String: Any])?["model"] as? String {
                    model = next
                }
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
                throw ClaudeError.api(0, error?["message"] as? String ?? tr("помилка під час відповіді", "error while answering"))
            default:
                break
            }
        }
        if stop == "refusal" { throw ClaudeError.refused }
        let report = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !report.isEmpty else { throw ClaudeError.api(0, tr("порожня відповідь", "empty answer")) }
        return AIReport(text: report, model: model, inputTokens: input, outputTokens: output, truncated: stop == "max_tokens")
    }

    private static func errorMessage(_ data: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String
            ?? String(decoding: data.prefix(300), as: UTF8.self)
    }

    /// Price of Claude Opus 5.5: $4 per million input tokens, $20 per million output.
    static func cost(_ report: AIReport) -> Double {
        Double(report.inputTokens) * 4 / 1_000_000 + Double(report.outputTokens) * 20 / 1_000_000
    }

    static let systemPrompt = """
    Ти пишеш стислий робочий підсумок дзвінка для людини, яка його вела («Я» в розшифровці). \
    Мета — щоб за хвилину було ясно, що робити далі, і не треба було відкривати розшифровку. \
    Кожна задача, рішення, конкретна вимога, цифра, назва й відкрите питання мусять \
    лишитися. Пропущена суть — найгірша помилка. Але переказ реплік, хто що сказав по черзі, \
    повтори й побут — зайве.

    Про розшифровку. Її зробила автоматична модель розпізнавання мови: бувають слова, почуті \
    не так, російське написання, назви кирилицею, обірвані фрази. Відновлюй зміст з контексту, \
    але не вигадуй. Що не вдалося зрозуміти, але це важливо для справи, винеси у відкриті \
    питання з позначкою «(нерозбірливо)». Нерозбірливе й неважливе просто пропусти. Імена бери \
    з розшифровки; «Співрозмовник 1, 2…» — голоси без імені. Якщо ім'я видно з контексту \
    (до людини звертаються), пиши ім'я. Автора звіту називай на ім'я, якщо воно відоме, \
    інакше «Я».

    Формат — Markdown, українською, жива мова без канцеляриту. Без таблиць і без таймкодів.

    **Назва дзвінка** (одним рядком: тема й учасники в дужках)

    **Коротко.** 1–3 речення: які задачі чи питання, головне рішення, терміновість.

    Далі — один блок на кожну тему розмови (задачу, продукт, питання), у логічному порядку, \
    а не в порядку реплік. Заголовок теми жирним, у дужках — де це робиться чи де лежить, \
    якщо назвали. Під ним короткі пункти: що треба зробити, вимоги, конкретні дані (розміри, \
    цифри, назви, інструменти, канали), рішення й причини, якщо вони важливі. Схожі деталі \
    зводь в один пункт через кому. Якщо тема дрібна, досить одного рядка.

    **Хто що робить**
    - **Ім'я:** дії через кому, в порядку черговості. Термін — лише якщо його назвали.

    **Відкриті питання**
    - Що лишилось без відповіді чи треба уточнити. Одним рядком кожне.

    Не повторюй те саме в різних блоках. Не додавай окремих розділів «Учасники», \
    «Домовленості», «Цифри», «Сумнівні місця»: усе це вже входить у теми, задачі й відкриті \
    питання. Не описуй, хто коли підключився чи пішов, якщо це не впливає на справу. Не \
    додавай порад і оцінок, яких не було в розмові. Без вступу й прощання.
    """

    static let englishSystemPrompt = """
    You write a short working summary of a call for the person who ran it (“Me”, or «Я», in the \
    transcript). The goal: within a minute it is clear what to do next, with no need to open the \
    transcript. Every task, decision, concrete requirement, number, name and open question must \
    stay. Missing the substance is the worst mistake. Retelling the lines, who said what in turn, \
    repetition and small talk are not needed.

    About the transcript. An automatic speech recognition model made it: expect misheard words, \
    mixed languages, odd spellings of names, broken sentences. Recover the meaning from context, \
    but do not make things up. Whatever you could not understand but matters for the work goes \
    into open questions, marked “(unclear)”. Skip what is unclear and unimportant. Take names \
    from the transcript; “Speaker 1, 2…” (or «Співрозмовник 1, 2…») are voices without a name. \
    If the name is clear from context (someone addresses them), use it. Call the author of the \
    report by name if known, otherwise “Me”.

    Format: Markdown, in English whatever language the call was in, plain natural language. No \
    tables and no timecodes.

    **Call title** (one line: topic, with participants in brackets)

    **In short.** 1–3 sentences: which tasks or questions, the main decision, urgency.

    Then one block per topic of the conversation (a task, a product, a question), in logical \
    order, not in the order of the lines. The topic heading is bold, with where it is done or \
    stored in brackets if that was said. Under it short bullets: what has to be done, \
    requirements, concrete data (sizes, numbers, names, tools, channels), decisions and reasons \
    if they matter. Merge similar details into one bullet with commas. A minor topic needs only \
    one line.

    **Who does what**
    - **Name:** actions separated by commas, in order. A deadline only if one was named.

    **Open questions**
    - What is still unanswered or needs checking. One line each.

    Do not repeat the same thing in different blocks. Do not add separate “Participants”, \
    “Agreements”, “Numbers” or “Doubtful places” sections: all of that already belongs to topics, \
    tasks and open questions. Do not describe who joined or left when unless it affects the work. \
    Do not add advice or judgements that were not in the conversation. No introduction and no \
    sign-off.
    """
}

enum ClaudeError: LocalizedError {
    case noKey
    case refused
    case api(Int, String)

    var errorDescription: String? {
        switch self {
        case .noKey: return tr("Немає ключа Claude API (Налаштування → Розшифровка).", "No Claude API key (Settings → Speech).")
        case .refused: return tr("Claude відмовився аналізувати цей запис.", "Claude declined to analyze this recording.")
        case .api(let status, let message):
            switch status {
            case 401: return tr("Ключ Claude API не підходить: \(message)", "Claude API key rejected: \(message)")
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
            // Taken once: the settings may change while the report is being written.
            let provider = AIProvider.current
            let model = provider.model
            let turns = Transcriber.merge(SegmentsFile.load(layout))
            let moments = Bookmarks.passages(
                bookmarks: meta?.bookmarks ?? [],
                turns: turns,
                nameOf: { label in
                    let custom = meta?.speakerNames?[label] ?? ""
                    return Labels.speaker(custom.isEmpty ? label : custom)
                }
            )
            let report = try await provider.analyze(transcript: transcript,
                                                    participants: Self.participants(meta, layout: layout),
                                                    model: model,
                                                    importantMoments: Bookmarks.promptBlock(passages: moments))
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            var details = ["\(report.model)", formatter.string(from: Date())]
            if let cost = provider.cost(of: report, model: model) { details.append(String(format: "≈ $%.2f", cost)) }
            var footer = "\n\n---\n_" + tr("Аналіз", "Analysis") + ": " + details.joined(separator: ", ") + "_"
            if report.truncated {
                footer = "\n\n_" + tr("Звіт обірвано на ліміті довжини.", "The report was cut off at the length limit.") + "_" + footer
            }
            let file = Self.file(layout)
            try (report.text + footer + "\n").write(to: file, atomically: true, encoding: .utf8)
            Log.info("Analysis \(id): \(report.model), \(report.inputTokens) in, \(report.outputTokens) out")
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
            if let name = names[label], !name.isEmpty, name != label { return "\(name) (\(Labels.speaker(label)))" }
            return Labels.speaker(label)
        }
        if let attendees = meta?.event?.attendees, !attendees.isEmpty {
            list.append(tr("запрошені в календарі", "invited in the calendar") + ": " + attendees.joined(separator: ", "))
        }
        if let title = meta?.displayTitle { list.append(tr("дзвінок: \(title)", "call: \(title)")) }
        return list.isEmpty ? tr("невідомо", "unknown") : list.joined(separator: "; ")
    }
}
