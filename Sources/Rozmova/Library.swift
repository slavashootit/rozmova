import Combine
import Foundation

/// One call in the dashboard, read from its history folder.
struct CallRecord: Identifiable {
    let id: String
    var meta: SessionMeta
    /// Speech pieces with speakers; empty for calls transcribed before segments were saved.
    let pieces: [Segment]

    var layout: Layout {
        let media = meta.mediaFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? Prefs.recordingsFolder.appendingPathComponent(id, isDirectory: true)
        return Layout(name: id, mediaFolder: media)
    }

    /// The event, else who was there, else the app: "Олексій, Максим" beats `Meet: "grz-torn-ecj"`.
    var title: String {
        if let event = meta.event?.title { return Labels.eventTitle(event) }
        // Unnamed voices are left out: checked on the stored label, then shown translated.
        let people = speakers.filter { speaker in
            let custom = meta.speakerNames?[speaker] ?? ""
            return speaker != Transcriber.me && !(custom.isEmpty ? speaker : custom).hasPrefix(Transcriber.them)
        }
        .map { name(of: $0) }
        let unique = people.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !unique.isEmpty {
            let shown = unique.prefix(3).joined(separator: ", ")
            return unique.count > 3 ? shown + tr(" і ще \(unique.count - 3)", " and \(unique.count - 3) more") : shown
        }
        if meta.title?.hasPrefix("Meet:") == true { return tr("Зустріч у Meet", "Meet meeting") }
        if meta.title == nil, meta.app == Labels.manualApp { return tr("Запис без назви", "Untitled recording") }
        return meta.displayTitle
    }

    /// The whole conversation as plain text for pasting elsewhere: who said what, and when.
    var clipboardText: String {
        let header = "\(title)\n\(Format.day(meta.started)), \(Format.timeRange(meta.started, meta.duration))"
        let lines = turns.map { "[\(Timecode.string($0.start))] \(name(of: $0.speaker)): \($0.text)" }
        return ([header, ""] + lines).joined(separator: "\n")
    }

    /// Too short to be a conversation (a test, a mis-click): kept, but out of the numbers.
    var isShort: Bool { meta.duration < CallRecord.shortSeconds }
    static let shortSeconds = 60.0
    var turns: [Segment] { Transcriber.merge(pieces) }

    /// Labels in order of first appearance, "Я" first.
    var speakers: [String] {
        var seen: [String] = []
        for piece in pieces where !seen.contains(piece.speaker) {
            seen.append(piece.speaker)
        }
        return seen.filter { $0 == Transcriber.me } + seen.filter { $0 != Transcriber.me }
    }

    func name(of speaker: String) -> String {
        let custom = meta.speakerNames?[speaker] ?? ""
        return Labels.speaker(custom.isEmpty ? speaker : custom)
    }

    /// Lowercased title, app and everything said, for search.
    let searchText: String
    /// Computed once on load; nil for calls without speech pieces.
    let stats: CallStats?

    init(id: String, meta: SessionMeta, pieces: [Segment]) {
        self.id = id
        self.meta = meta
        self.pieces = pieces
        self.searchText = ([meta.displayTitle, meta.app, Labels.app(meta.app)] + (meta.speakerNames ?? [:]).values + pieces.map(\.text)).joined(separator: " ").lowercased()
        self.stats = pieces.isEmpty ? nil : CallStats(pieces: pieces, language: meta.language)
    }

    var summary: CallSummary {
        CallSummary(started: meta.started, duration: meta.duration, app: meta.app, stats: stats,
                    names: meta.speakerNames ?? [:])
    }
}

struct WeekGroup: Identifiable {
    let id: String
    let calls: [CallRecord]
}

/// All calls from History, newest first, plus search and renaming.
@MainActor
final class CallLibrary: ObservableObject {
    @Published private(set) var calls: [CallRecord] = []
    /// Sidebar rows that show the overview or the calendar instead of a call.
    static let overviewID = "overview"
    static let calendarID = "calendar"
    static let peopleID = "people"
    static let askID = "ask"

    /// Everyone with voice samples, for the "Люди" page.
    @Published private(set) var people: [Person] = []

    @Published var query = ""
    @Published var selection: String? = CallLibrary.overviewID
    @Published var period = Period(rawValue: Prefs.period) ?? .all {
        didSet { Prefs.period = period.rawValue }
    }
    /// Any date in the month the calendar shows.
    @Published var month = Date()
    /// The day whose calls and meetings are listed under the calendar.
    @Published var day: Date? = Date()

    /// The "delete the recording" / "delete the whole call" questions for the selected call.
    @Published var askDeleteMedia = false
    @Published var askDeleteCall = false

    /// Set by AppDelegate: the window's "Record" and "Settings" buttons.
    var onToggleRecording: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    @Published var recording = false

    /// Set by AppDelegate: transcribe a call again (while its separate tracks still exist).
    var onReprocess: (Layout) -> Void = { _ in }
    /// Persist failed (rename / merge / meta): surfaced as a notification.
    var onSaveFailure: (String) -> Void = { _ in }

    var selected: CallRecord? { calls.first { $0.id == selection } }

    /// Generation so a slow reload does not overwrite a newer one.
    private var reloadGeneration = 0

    var overview: Overview { Overview(calls.filter { !$0.isShort }.map(\.summary), period: period) }

    /// How many calls are running through transcription now (set by the app).
    @Published var processing = 0
    @Published var showShort = false
    /// People whose full list of voice samples is open on the "Люди" page.
    @Published var openSamples: Set<String> = []

    /// Questions of this run of the app, newest first. Not saved to disk.
    @Published private(set) var recentQuestions: [RecentQuestion] = []
    struct RecentQuestion: Identifiable, Equatable {
        let text: String
        let date: Date
        var id: String { text }
    }
    /// The search in progress, so "Cancel" can stop waiting for it.
    private var askTask: Task<Void, Never>?
    private var askGeneration = 0

    /// "Ask your calls" field + answer.
    @Published var askQuery = ""
    @Published var askBusy = false
    @Published var askAnswer: AskCalls.Answer?
    /// Reminders sheet for the selected call.
    @Published var remindersOpen = false
    @Published var reminderTasks: [CallTaskDraft] = []
    @Published var reminderListID: String = ""
    @Published var reminderBusy = false
    @Published var reminderNote = ""
    /// False for a hint, true when something failed.
    @Published var reminderNoteWarns = false

    var shortCalls: [CallRecord] { calls.filter(\.isShort) }

    /// The question the shown answer belongs to (the field may be edited meanwhile).
    private(set) var askedQuestion = ""
    /// Where Back on the answer page returns. Nil sends the reader to Overview.
    private var askReturn: String?

    func openAskPage() {
        if selection != Self.askID {
            askReturn = selection
        }
        selection = Self.askID
    }

    func leaveAskPage() {
        selection = askReturn ?? Self.overviewID
        askReturn = nil
    }

    /// In-memory fixture for the design snapshot harness. Does not read or write History.
    func installDesignPreview(calls: [CallRecord], selection: String) {
        self.calls = calls
        DS.assignColors(to: calls)
        self.selection = selection
        loaded = true
    }

    func installDesignPeople(_ people: [Person]) {
        self.people = people
        loaded = true
    }

    func installDesignAsk(question: String, answer: AskCalls.Answer) {
        askedQuestion = question
        askQuery = ""
        askAnswer = answer
        askBusy = false
        selection = Self.askID
    }

    func installDesignReminders(tasks: [CallTaskDraft]) {
        reminderTasks = tasks
        reminderBusy = false
        reminderNote = ""
        reminderNoteWarns = false
        remindersOpen = true
    }

    func askCalls() {
        let q = askQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !askBusy else { return }
        let earlier: AskCalls.Earlier? = {
            guard let answer = askAnswer, !askedQuestion.isEmpty, q != askedQuestion else { return nil }
            let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return AskCalls.Earlier(question: askedQuestion, answer: text)
        }()
        askBusy = true
        askAnswer = nil
        askedQuestion = q
        askQuery = ""
        selection = Self.askID
        recentQuestions.removeAll { $0.text == q }
        recentQuestions.insert(RecentQuestion(text: q, date: Date()), at: 0)
        recentQuestions = Array(recentQuestions.prefix(5))
        let snapshot = calls
        askGeneration += 1
        let generation = askGeneration
        askTask = Task {
            let answer = await AskCalls.answer(query: q, calls: snapshot, earlier: earlier)
            await MainActor.run {
                // A cancelled search that answers late is ignored.
                guard generation == self.askGeneration else { return }
                self.askAnswer = answer
                self.askBusy = false
            }
        }
    }

    /// Stops waiting and gives the question back to the field.
    func cancelAsk() {
        guard askBusy else { return }
        askGeneration += 1
        askTask?.cancel()
        askBusy = false
        askQuery = askedQuestion
        askedQuestion = ""
    }

    /// Back to the empty page, ready for a new question.
    func resetAsk() {
        askAnswer = nil
        askedQuestion = ""
        askQuery = ""
    }

    func prepareReminders(for call: CallRecord) {
        remindersOpen = true
        reminderBusy = true
        reminderNote = ""
        reminderNoteWarns = false
        reminderTasks = []
        reminderListID = ""
        let callCopy = call
        Task {
            let allowed = await RemindersExport.requestAccess()
            guard allowed else {
                await MainActor.run {
                    self.reminderBusy = false
                    self.reminderNote = tr("Немає доступу до Нагадувань.", "No access to Reminders.")
                    self.reminderNoteWarns = true
                }
                return
            }
            // Do not create the Rozmova list yet — only when the user presses Add.
            let existingID = await Task.detached {
                RemindersExport.existingRozmovaList()?.calendarIdentifier ?? ""
            }.value
            do {
                let tasks = try await RemindersExport.extractTasks(for: callCopy)
                await MainActor.run {
                    self.reminderListID = existingID
                    self.reminderTasks = tasks.isEmpty
                        ? [CallTaskDraft(who: "", what: "", due: nil)]
                        : tasks
                    self.reminderBusy = false
                    if tasks.isEmpty {
                        self.reminderNote = tr("Автоматично задач не знайдено — допиши рядок нижче або натисни «Додати рядок».",
                                               "No tasks were extracted — fill in the row below or press “Add row”.")
                        self.reminderNoteWarns = false
                    }
                }
            } catch {
                await MainActor.run {
                    self.reminderTasks = [CallTaskDraft(who: "", what: "", due: nil)]
                    self.reminderBusy = false
                    self.reminderNote = error.localizedDescription
                    self.reminderNoteWarns = true
                }
            }
        }
    }

    func addBlankReminderTask() {
        reminderTasks.append(CallTaskDraft(who: "", what: "", due: nil))
    }

    func saveReminders(for call: CallRecord) {
        let tasks = reminderTasks
        let title = call.title
        let date = call.meta.started
        reminderBusy = true
        reminderNote = ""
        reminderNoteWarns = false
        Task.detached(priority: .userInitiated) {
            do {
                let list = try RemindersExport.defaultList()
                try RemindersExport.add(tasks: tasks, list: list, callTitle: title, callDate: date)
                await MainActor.run {
                    self.reminderListID = list.calendarIdentifier
                    self.reminderNote = tr("Додано в Нагадування.", "Added to Reminders.")
                    self.remindersOpen = false
                    self.reminderBusy = false
                }
            } catch {
                await MainActor.run {
                    self.reminderNote = error.localizedDescription
                    self.reminderNoteWarns = true
                    self.reminderBusy = false
                }
            }
        }
    }

    /// False until the first read from disk is done: until then "no calls" would be a lie.
    @Published private(set) var loaded = false

    func reload() {
        reloadGeneration += 1
        let generation = reloadGeneration
        let history = Prefs.historyFolder
        Task.detached(priority: .userInitiated) {
            let loaded = Self.loadCalls(from: history)
            await MainActor.run {
                guard generation == self.reloadGeneration else { return }
                self.calls = loaded
                DS.assignColors(to: loaded)
                self.loaded = true
                self.linkEvents()
                self.people = People.load()
                let pages = [Self.overviewID, Self.calendarID, Self.peopleID, Self.askID]
                if self.selection == nil
                    || (!pages.contains(self.selection!) && !self.calls.contains(where: { $0.id == self.selection })) {
                    self.selection = Self.overviewID
                }
            }
        }
    }

    /// Disk work for `reload` — safe off the main actor.
    nonisolated private static func loadCalls(from history: URL) -> [CallRecord] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: history, includingPropertiesForKeys: nil,
                                                    options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder -> CallRecord? in
            let layout = Layout(name: folder.lastPathComponent, mediaFolder: folder)
            guard let meta = try? SessionMeta.load(from: layout) else { return nil }
            return CallRecord(id: layout.name, meta: meta, pieces: SegmentsFile.load(layout))
        }
        .sorted { $0.meta.started > $1.meta.started }
    }

    /// Names calls recorded before Calendar access (or before this version) after their events.
    /// One Calendar query per month, not per call.
    private func linkEvents() {
        let calendar = CalendarEvents.shared
        guard calendar.hasAccess, !Prefs.isDemo else { return }
        let unlinked = calls.indices.filter { calls[$0].meta.event == nil }
        let months = Dictionary(grouping: unlinked) { index in
            Calendar.current.dateInterval(of: .month, for: calls[index].meta.started)?.start ?? .distantPast
        }
        for indices in months.values {
            let from = indices.map { calls[$0].meta.started }.min() ?? Date()
            let to = indices.map { calls[$0].meta.started.addingTimeInterval(max(calls[$0].meta.duration, 60)) }.max() ?? from
            let events = calendar.events(from: from, to: to)
            guard !events.isEmpty else { continue }
            for index in indices {
                var call = calls[index]
                guard let event = CalendarEvents.best(start: call.meta.started, duration: call.meta.duration,
                                                      among: events) else { continue }
                call.meta.event = event.link
                do {
                    try call.meta.save(to: call.layout)
                    if !call.pieces.isEmpty {
                        try Transcript.write(meta: call.meta, layout: call.layout, turns: call.turns)
                    }
                } catch {
                    Log.info("Linking \(call.id) to an event failed: \(error.localizedDescription)")
                }
                calls[index] = CallRecord(id: call.id, meta: call.meta, pieces: call.pieces)
            }
        }
    }

    /// While searching: the words around the first match, for the sidebar row.
    func snippet(for call: CallRecord) -> String? {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return nil }
        for piece in call.pieces {
            guard let range = piece.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let text = piece.text
            let start = text.index(range.lowerBound, offsetBy: -30, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
            return (start > text.startIndex ? "…" : "") + text[start..<end].trimmingCharacters(in: .whitespaces)
                + (end < text.endIndex ? "…" : "")
        }
        return nil
    }

    /// Calls that started on this day, earliest first.
    func calls(onDay day: Date) -> [CallRecord] {
        calls.filter { Calendar.current.isDate($0.meta.started, inSameDayAs: day) }
            .sorted { $0.meta.started < $1.meta.started }
    }

    var weeks: [WeekGroup] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        // While searching everything is looked through; otherwise the short ones wait in their own group.
        let found = needle.isEmpty ? calls.filter { !$0.isShort } : calls.filter { $0.searchText.contains(needle) }
        let calendar = Calendar(identifier: .iso8601)
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateFormat = tr("d MMM", "MMM d")
        var groups: [WeekGroup] = []
        for call in found {
            guard let week = calendar.dateInterval(of: .weekOfYear, for: call.meta.started) else { continue }
            let end = week.end.addingTimeInterval(-1)
            let range = "\(formatter.string(from: week.start)) – \(formatter.string(from: end))"
            let title = tr("Тиждень \(range)", range)
            if let last = groups.last, last.id == title {
                groups[groups.count - 1] = WeekGroup(id: title, calls: last.calls + [call])
            } else {
                groups.append(WeekGroup(id: title, calls: [call]))
            }
        }
        return groups
    }

    /// Calls where this person was named, newest first.
    func calls(with name: String) -> [CallRecord] {
        calls.filter { $0.meta.speakerNames?.values.contains(name) == true }
    }

    /// Moves the recording (video, audio, separate tracks) to the Trash. The transcript,
    /// statistics and names stay in History, so the call keeps counting in the overview.
    func deleteMedia(of id: String) {
        guard let index = calls.firstIndex(where: { $0.id == id }) else { return }
        var call = calls[index]
        trashMedia(call.layout)
        call.meta.mediaDeleted = true
        calls[index] = call
        do {
            try call.meta.save(to: call.layout)
        } catch {
            Log.info("Saving \(id) after deleting its media failed: \(error.localizedDescription)")
            onSaveFailure(tr("Не вдалося зберегти стан після видалення запису: \(error.localizedDescription)",
                             "Couldn't save state after deleting the recording: \(error.localizedDescription)"))
        }
    }

    /// Moves everything about the call to the Trash: recording, transcript, statistics.
    func deleteCall(_ id: String) {
        guard let index = calls.firstIndex(where: { $0.id == id }) else { return }
        let layout = calls[index].layout
        trashMedia(layout)
        trash(layout.history)
        // Drop voice samples that pointed at this call (History is gone).
        People.forget(call: id)
        people = People.load()
        calls.remove(at: index)
        if selection == id {
            selection = Self.overviewID
        }
    }

    private func trashMedia(_ layout: Layout) {
        trash(layout.video)
        trash(layout.audio)
        trash(layout.raw)
        // The media folder is made for this one call: drop it once nothing visible is left.
        let fm = FileManager.default
        if layout.mediaFolder.lastPathComponent == layout.name,
           let left = try? fm.contentsOfDirectory(at: layout.mediaFolder, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles]), left.isEmpty {
            trash(layout.mediaFolder)
        }
    }

    private func trash(_ url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        do {
            try fm.trashItem(at: url, resultingItemURL: nil)
        } catch {
            Log.info("Moving \(url.lastPathComponent) to the Trash failed: \(error.localizedDescription)")
        }
    }

    /// "24 дзвінки з 11 жовт. 2026": everything History holds, whatever period is picked.
    var historyNote: String? {
        let real = calls.filter { !$0.isShort }
        guard let first = real.last?.meta.started else { return nil }
        let short = calls.count - real.count
        return tr("В історії \(Format.calls(real.count)) з \(Format.shortDay(first))",
                  "\(Format.calls(real.count)) in history since \(Format.shortDay(first))")
            + (short > 0 ? tr(" · ще \(short) коротких записів не в цифрах",
                              " · \(plural(short, "short recording")) not counted") : "")
    }

    /// Saves the name, rewrites the .txt with it and remembers the voice under that name.
    func rename(_ speaker: String, to name: String, in id: String) {
        guard let index = calls.firstIndex(where: { $0.id == id }) else { return }
        var call = calls[index]
        var names = call.meta.speakerNames ?? [:]
        names[speaker] = name.trimmingCharacters(in: .whitespaces)
        call.meta.speakerNames = names
        // Typed by you now, so it is no longer a guess and may teach later calls.
        call.meta.recognized?.removeAll { $0 == speaker }
        call.meta.suggested?[speaker] = nil
        calls[index] = call
        save(call)
        if speaker != Transcriber.me {
            People.assign(call: id, label: speaker, print: VoiceBook.loadPrints(call.layout)[speaker],
                          seconds: People.spoken(in: call.pieces)[speaker] ?? 0, name: names[speaker] ?? "")
            people = People.load()
        }
    }

    /// Names to offer for a voice of this call: the invited people first, then everyone you
    /// have named before; without the names this call already uses.
    func nameIdeas(for call: CallRecord) -> [String] {
        let used = Set((call.meta.speakerNames ?? [:]).values)
        var ideas: [String] = []
        let known = people.sorted { $0.samples.count > $1.samples.count }.map(\.name)
        for name in (call.meta.event?.attendees ?? []) + known
        where name != Transcriber.me && !used.contains(name) && !ideas.contains(name) {
            ideas.append(name)
        }
        return Array(ideas.prefix(12))
    }

    /// The person is called differently from now on: in every call and in the voice samples.
    /// Renaming to an existing name joins the two people.
    func renamePerson(_ old: String, to new: String) {
        let new = new.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != old, old != Transcriber.me, new != Transcriber.me else { return }
        for index in calls.indices {
            var call = calls[index]
            guard let names = call.meta.speakerNames, names.values.contains(old)
                    || (call.meta.suggested ?? [:]).values.contains(old) else { continue }
            call.meta.speakerNames = names.mapValues { $0 == old ? new : $0 }
            call.meta.suggested = call.meta.suggested?.mapValues { $0 == old ? new : $0 }
            calls[index] = call
            save(call)
        }
        People.rename(old, to: new)
        people = People.load()
    }

    /// This recording no longer teaches what the person sounds like; the call keeps its names.
    func removeSample(_ sample: VoiceSample) {
        People.assign(call: sample.call, label: sample.label, print: nil, seconds: 0, name: "")
        people = People.load()
    }

    /// "Yes, that is them": a guessed or offered name becomes a name you set.
    func confirm(_ speaker: String, in id: String) {
        guard let call = calls.first(where: { $0.id == id }) else { return }
        let name = call.meta.suggested?[speaker] ?? call.meta.speakerNames?[speaker] ?? ""
        guard !name.isEmpty else { return }
        rename(speaker, to: name, in: id)
    }

    /// Two labels were one person: everything `speaker` said goes to `target`.
    func merge(_ speaker: String, into target: String, in id: String) {
        guard let index = calls.firstIndex(where: { $0.id == id }), speaker != target else { return }
        var call = calls[index]
        let pieces = call.pieces.map { piece -> Segment in
            var piece = piece
            if piece.speaker == speaker { piece.speaker = target }
            return piece
        }
        call.meta.speakerNames?[speaker] = nil
        call.meta.recognized?.removeAll { $0 == speaker }
        call.meta.suggested?[speaker] = nil
        var prints = VoiceBook.loadPrints(call.layout)
        prints[speaker] = nil
        do {
            try SegmentsFile.save(pieces, to: call.layout)
            if !prints.isEmpty {
                try VoiceBook.save(prints, to: call.layout)
            }
        } catch {
            Log.info("Merging voices failed: \(error.localizedDescription)")
            onSaveFailure(tr("Не вдалося об'єднати голоси: \(error.localizedDescription)",
                             "Couldn't merge voices: \(error.localizedDescription)"))
            return
        }
        People.assign(call: id, label: speaker, print: nil, seconds: 0, name: "")
        people = People.load()
        call = CallRecord(id: id, meta: call.meta, pieces: pieces)
        calls[index] = call
        save(call)
    }

    private func save(_ call: CallRecord) {
        do {
            try call.meta.save(to: call.layout)
            if !call.pieces.isEmpty {
                try Transcript.write(meta: call.meta, layout: call.layout, turns: call.turns)
            }
        } catch {
            Log.info("Saving \(call.id) failed: \(error.localizedDescription)")
            onSaveFailure(tr("Не вдалося зберегти «\(call.id)»: \(error.localizedDescription)",
                             "Couldn't save “\(call.id)”: \(error.localizedDescription)"))
        }
    }
}
