import EventKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A task extracted from a call report / transcript for the Reminders sheet.
struct CallTaskDraft: Identifiable, Equatable {
    var id = UUID()
    var who: String
    var what: String
    var due: Date?
    var included: Bool = true
}

/// Adds selected call tasks to macOS Reminders (EventKit). Permission is requested only here.
enum RemindersExport {
    static let listName = "Rozmova"

    /// One store for the session — EventKit is not MainActor-safe to recreate on every call.
    private static let sharedStore = EKEventStore()

    static func store() -> EKEventStore { sharedStore }

    static func requestAccess() async -> Bool {
        let store = sharedStore
        do {
            return try await store.requestFullAccessToReminders()
        } catch {
            Log.info("Reminders access failed: \(error.localizedDescription)")
            return false
        }
    }

    static func lists() -> [EKCalendar] {
        sharedStore.calendars(for: .reminder)
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Existing "Rozmova" list if present; does not create.
    static func existingRozmovaList() -> EKCalendar? {
        sharedStore.calendars(for: .reminder).first(where: { $0.title == listName })
    }

    /// Finds or creates the "Rozmova" reminders list (call only when the user presses Add).
    static func defaultList() throws -> EKCalendar {
        if let existing = existingRozmovaList() { return existing }
        let store = sharedStore
        guard let source = store.defaultCalendarForNewReminders()?.source
                ?? store.sources.first(where: { $0.sourceType == .local || $0.sourceType == .calDAV }) else {
            throw RemindersError.noSource
        }
        let calendar = EKCalendar(for: .reminder, eventStore: store)
        calendar.title = listName
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    static func add(tasks: [CallTaskDraft], list: EKCalendar, callTitle: String, callDate: Date) throws {
        let store = sharedStore
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let note = tr("З дзвінка «\(callTitle)» · \(formatter.string(from: callDate))",
                      "From call “\(callTitle)” · \(formatter.string(from: callDate))")
        for task in tasks where task.included {
            let reminder = EKReminder(eventStore: store)
            reminder.calendar = list
            reminder.title = task.who.isEmpty ? task.what : "\(task.who): \(task.what)"
            reminder.notes = note
            if let due = task.due {
                // All-day: year/month/day only in the user's calendar (EKReminder has no isAllDay).
                reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: due)
            }
            try store.save(reminder, commit: false)
        }
        try store.commit()
    }

    /// Parse "YYYY-MM-DD" in the user's calendar (local midnight of that day).
    static func parseDueDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let stamp = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
        let parts = stamp.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return Calendar.current.date(from: components)
    }

    /// Parse a JSON array from the model: [{who,what,due}].
    static func parseTasks(from json: String) -> [CallTaskDraft] {
        struct Row: Decodable {
            var who: String?
            var what: String?
            var due: String?
        }
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        let slice: Substring
        if let start = trimmed.firstIndex(of: "["), let end = trimmed.lastIndex(of: "]") {
            slice = trimmed[start...end]
        } else {
            slice = Substring(trimmed)
        }
        guard let rows = try? JSONDecoder().decode([Row].self, from: Data(slice.utf8)) else { return [] }
        return rows.compactMap { row in
            let what = (row.what ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !what.isEmpty else { return nil }
            return CallTaskDraft(who: (row.who ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                 what: what, due: parseDueDate(row.due))
        }
    }

    static func extractionPrompt(transcriptOrReport: String, participants: String) -> String {
        tr("""
        Учасники: \(participants)

        Витягни задачі / домовленості «хто що робить» з тексту нижче.
        Відповідь — ЛИШЕ JSON-масив об'єктів з полями who, what, due (due як YYYY-MM-DD або null).
        Без markdown і без коментарів.

        <text>
        \(transcriptOrReport)
        </text>
        """, """
        Participants: \(participants)

        Extract action items / “who does what” from the text below.
        Reply with ONLY a JSON array of objects with fields who, what, due (due as YYYY-MM-DD or null).
        No markdown and no commentary.

        <text>
        \(transcriptOrReport)
        </text>
        """)
    }

    @MainActor
    static func extractTasks(for call: CallRecord) async throws -> [CallTaskDraft] {
        let provider = AIProvider.current
        guard provider.isReady else { throw AIError.noSetup }
        let source = (try? String(contentsOf: Analyst.file(call.layout), encoding: .utf8)) ?? call.clipboardText
        let participants = call.speakers.map { call.name(of: $0) }.joined(separator: "; ")
        let prompt = extractionPrompt(transcriptOrReport: source, participants: participants)
        let raw: String
        switch provider {
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26, *) {
                raw = try await LanguageModelSession().respond(to: prompt).content
            } else {
                throw AIError.noSetup
            }
            #else
            throw AIError.noSetup
            #endif
        case .anthropic:
            raw = try await Claude.complete(user: prompt, system: "Return JSON only. No markdown.", model: provider.model).text
        case .xai, .openai, .custom:
            let base: String
            switch provider {
            case .xai: base = "https://api.x.ai/v1"
            case .openai: base = "https://api.openai.com/v1"
            case .custom: base = Prefs.aiBaseURL
            default: base = ""
            }
            let key = await Task.detached { provider.apiKey() }.value
            let service = OpenAICompatible.Service(name: provider.name, baseURL: base, key: key,
                                                   model: provider.model, includeUsage: provider != .custom)
            raw = try await OpenAICompatible.complete(service, system: "Return JSON only.", user: prompt).text
        }
        return parseTasks(from: raw)
    }
}

enum RemindersError: LocalizedError {
    case noSource

    var errorDescription: String? {
        tr("Немає джерела для списку Нагадувань.", "No source available for a Reminders list.")
    }
}
