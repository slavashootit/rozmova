import AppKit
import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device call report via Apple Foundation Models (macOS 26+ / Apple Intelligence).
/// Builds and runs without the framework on older SDKs / CI (`canImport` + availability).
enum AppleOnDevice {
    /// Soft chunk size for the small on-device context window (characters).
    static let chunkCharacters = 6_000

    enum AvailabilityKind: Equatable {
        case ready
        case unsupportedOS
        case frameworkMissing
        case appleIntelligenceOff
        case modelNotReady
        case other(String)

        var hint: String {
            switch self {
            case .ready:
                return ""
            case .unsupportedOS:
                return tr("Потрібен macOS 26 або новіший з Apple Intelligence.",
                          "Needs macOS 26 or newer with Apple Intelligence.")
            case .frameworkMissing:
                return tr("На цій системі немає фреймворку Foundation Models.",
                          "This system has no Foundation Models framework.")
            case .appleIntelligenceOff:
                return tr("Увімкни Apple Intelligence в System Settings → Apple Intelligence & Siri.",
                          "Turn on Apple Intelligence in System Settings → Apple Intelligence & Siri.")
            case .modelNotReady:
                return tr("Модель ще завантажується або готується. Зачекай і спробуй знову.",
                          "The model is still downloading or preparing. Wait and try again.")
            case .other(let detail):
                return detail
            }
        }

        var settingsURL: URL? {
            // Apple Intelligence pane (best-effort deep link).
            URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?AppleIntelligence")
                ?? URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")
        }
    }

    static var availability: AvailabilityKind {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            return mapAvailability(SystemLanguageModel.default.availability)
        }
        return .unsupportedOS
        #else
        return .frameworkMissing
        #endif
    }

    static var isReady: Bool { availability == .ready }

    /// Ukrainian is not in Foundation Models `supportedLanguages` on current macOS (probe: false).
    static func supportsUkrainian() -> Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            return SystemLanguageModel.default.supportsLocale(Locale(identifier: "uk"))
                || SystemLanguageModel.default.supportsLocale(Locale(identifier: "uk_UA"))
        }
        #endif
        return false
    }

    static func ukrainianWarning(forTranscriptLanguage code: String) -> String? {
        let lower = code.lowercased()
        guard lower.hasPrefix("uk") || lower == "auto" else { return nil }
        guard !supportsUkrainian() else { return nil }
        return tr("""
            Українська не входить до мов Apple Foundation Models на цій системі \
            (supportsLocale(uk) = false). Звіт може вийти англійською або слабшим за якістю.
            """, """
            Ukrainian is not among Apple Foundation Models languages on this system \
            (supportsLocale(uk) = false). The report may come out in English or weaker quality.
            """)
    }

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    private static func mapAvailability(_ value: SystemLanguageModel.Availability) -> AvailabilityKind {
        switch value {
        case .available:
            return .ready
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled:
                return .appleIntelligenceOff
            case .modelNotReady:
                return .modelNotReady
            default:
                return .other(String(describing: reason))
            }
        @unknown default:
            return .other(String(describing: value))
        }
    }
    #endif

    /// Chunk a transcript, summarise parts, then merge into one markdown report (same shape as cloud).
    static func analyze(transcript: String, participants: String, importantMoments: String = "") async throws -> AIReport {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { throw AIError.noSetup }
        guard case .available = SystemLanguageModel.default.availability else {
            throw AppleOnDeviceError.unavailable(availability.hint)
        }
        let chunks = chunk(transcript, size: chunkCharacters)
        var partials: [String] = []
        for (index, chunk) in chunks.enumerated() {
            let session = LanguageModelSession()
            let prompt = partialPrompt(chunk: chunk, index: index + 1, total: chunks.count,
                                       participants: participants, importantMoments: importantMoments)
            let response = try await session.respond(to: prompt)
            partials.append(response.content)
        }
        let merged: String
        if partials.count == 1 {
            merged = partials[0]
        } else {
            let session = LanguageModelSession()
            let response = try await session.respond(to: mergePrompt(partials: partials, participants: participants,
                                                                    importantMoments: importantMoments))
            merged = response.content
        }
        return AIReport(text: merged, model: "Apple Foundation Models",
                        inputTokens: 0, outputTokens: 0, truncated: false)
        #else
        throw AIError.noSetup
        #endif
    }

    /// Split transcript text into overlapping-free character chunks on paragraph boundaries when possible.
    static func chunk(_ text: String, size: Int) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [""] }
        guard trimmed.count > size else { return [trimmed] }
        var parts: [String] = []
        var start = trimmed.startIndex
        while start < trimmed.endIndex {
            var end = trimmed.index(start, offsetBy: size, limitedBy: trimmed.endIndex) ?? trimmed.endIndex
            if end < trimmed.endIndex {
                let window = trimmed[start..<end]
                if let breakAt = window.lastIndex(of: "\n") {
                    end = trimmed.index(after: breakAt)
                }
            }
            let piece = String(trimmed[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { parts.append(piece) }
            start = end
        }
        return parts.isEmpty ? [trimmed] : parts
    }

    private static func partialPrompt(chunk: String, index: Int, total: Int,
                                      participants: String, importantMoments: String) -> String {
        tr("""
        Ти пишеш стислий проміжний конспект частини \(index) з \(total) розшифровки дзвінка.
        Учасники: \(participants)
        \(importantMoments)
        Збережи факти, рішення, домовленості, відкриті питання й хто що робить. Пиши структурованим Markdown.
        Частина розшифровки:
        \(chunk)
        """, """
        Write a concise intermediate summary of part \(index) of \(total) of a call transcript.
        Participants: \(participants)
        \(importantMoments)
        Keep facts, decisions, agreements, open questions and who does what. Use structured Markdown.
        Transcript part:
        \(chunk)
        """)
    }

    private static func mergePrompt(partials: [String], participants: String, importantMoments: String) -> String {
        let body = partials.enumerated().map { "### Part \($0.offset + 1)\n\($0.element)" }.joined(separator: "\n\n")
        return tr("""
        Об'єднай проміжні конспекти в один докладний звіт про дзвінок (як повний call report).
        Учасники: \(participants)
        \(importantMoments)
        Структура: стислий підсумок; теми; рішення й домовленості; хто що робить (з дедлайнами, якщо були);
        відкриті питання. Markdown. Без вигаданих фактів.

        \(body)
        """, """
        Merge the intermediate notes into one detailed call report.
        Participants: \(participants)
        \(importantMoments)
        Structure: short summary; topics; decisions and agreements; who does what (with due dates if any);
        open questions. Markdown. Do not invent facts.

        \(body)
        """)
    }
}

enum AppleOnDeviceError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let hint): return hint
        }
    }
}
