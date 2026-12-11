import AppKit
import CoreAudio
import Foundation
@testable import RozmovaCore

/// Shared checks used by XCTest (CI / full Xcode) and the CLT-friendly executable runner.
@MainActor
public enum LogicSuite {
    public struct Failure: Equatable {
        public let name: String
        public let message: String
    }

    public static func runAll() -> [Failure] {
        var failures: [Failure] = []
        func check(_ name: String, _ body: () throws -> Void) {
            do {
                try body()
            } catch let error as SuiteError {
                failures.append(Failure(name: name, message: error.message))
            } catch {
                failures.append(Failure(name: name, message: error.localizedDescription))
            }
        }

        check("stats.talkShareAndPace", statsTalkShareAndPace)
        check("stats.questions", statsQuestions)
        check("stats.interruptions", statsInterruptions)
        check("stats.ukFillers", statsUkrainianFillers)
        check("stats.enFillers", statsEnglishFillers)
        check("stats.responsePause", statsResponsePause)
        check("stats.overview", statsOverview)
        check("transcript.merge", transcriptMerge)
        check("transcript.text", transcriptText)
        check("transcript.timecode", transcriptTimecode)
        check("people.distance", peopleDistance)
        check("people.carryOver", peopleCarryOver)
        check("people.assignRecognize", peopleAssignRecognize)
        check("people.forget", peopleForget)
        check("people.forgetKeepsUnrelated", peopleForgetKeepsUnrelated)
        check("groq.noKeyHint", groqNoKeyHint)
        check("migration.move", migrationMove)
        check("ai.endpoint", aiEndpoint)
        check("ai.userMessage", aiUserMessage)
        check("ai.cost", aiCost)
        check("l10n.labels", l10nLabels)
        check("l10n.trSource", l10nTrSource)
        check("misc.updater", miscUpdater)
        check("misc.updaterSignature", updaterSignature)
        check("misc.updaterReasons", updaterReasons)
        check("misc.calendar", miscCalendar)
        check("misc.knownApps", miscKnownApps)
        check("transcribe.emptyTrack", transcribeEmptyTrack)
        check("bookmarks.noRepeats", bookmarksNoRepeats)
        check("tap.prefixMatching", tapPrefixMatching)
        check("tap.fallbackDecision", tapFallbackDecision)
        check("tap.hostSeconds", tapHostSeconds)
        check("reliability.trackWriteHealth", reliabilityTrackWriteHealth)
        check("reliability.incompleteRecording", reliabilityIncompleteRecording)
        check("reliability.voiceDistanceLength", reliabilityVoiceDistanceLength)
        check("bookmarks.turnIndex", bookmarksTurnIndex)
        check("bookmarks.promptBlock", bookmarksPromptBlock)
        check("export.wrapSubtitle", exportWrapSubtitle)
        check("export.longTurnCues", exportLongTurnCues)
        check("export.vttEscape", exportVttEscape)
        check("export.srtVttTimes", exportSrtVttTimes)
        check("export.markdown", exportMarkdown)
        check("apple.chunk", appleChunk)
        check("apple.ukrainianGate", appleUkrainianGate)
        check("reminders.parseTasks", remindersParseTasks)
        check("reminders.parseDueDate", remindersParseDueDate)
        check("ask.retrieve", askRetrieve)
        check("ask.fitPassages", askFitPassages)
        check("ask.promptNumbers", askPromptNumbers)
        check("ask.citeMarkers", askCiteMarkers)
        check("ask.sourceGroups", askSourceGroups)
        check("bookmarks.clusters", bookmarksClusters)
        check("ai.userMessageBlankLine", aiUserMessageBlankLine)
        return failures
    }

    // MARK: - Helpers

    private struct SuiteError: Error {
        let message: String
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw SuiteError(message: message) }
    }

    private static func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "") throws {
        if a != b {
            throw SuiteError(message: message.isEmpty ? "\(String(describing: a)) != \(String(describing: b))" : message)
        }
    }

    private static func expectEqual(_ a: Double, _ b: Double, accuracy: Double, _ message: String = "") throws {
        if abs(a - b) > accuracy {
            throw SuiteError(message: message.isEmpty ? "\(a) != \(b) ±\(accuracy)" : message)
        }
    }

    private static func withDemoHome<T>(_ body: (URL) throws -> T) throws -> T {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("rozmova-suite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("ROZMOVA_HOME", home.path, 1)
        defer {
            unsetenv("ROZMOVA_HOME")
            try? FileManager.default.removeItem(at: home)
        }
        return try body(home)
    }

    // MARK: - Stats

    private static func statsTalkShareAndPace() throws {
        let me = Transcriber.me
        let pieces = [
            Segment(start: 0, end: 60, speaker: me, text: String(repeating: "слово ", count: 120)),
            Segment(start: 60, end: 90, speaker: Transcriber.them, text: "привіт"),
        ]
        let stats = CallStats(pieces: pieces, language: "uk")
        try expectEqual(stats.shares.count, 2)
        try expectEqual(stats.shares[0].id, me)
        try expectEqual(stats.shares[0].seconds, 60, accuracy: 0.01)
        try expectEqual(stats.myPace, Optional(120))
        try expect(CallStats(pieces: [Segment(start: 0, end: 10, speaker: me, text: "мало")], language: "uk").myPace == nil,
                   "pace should be nil for short speech")
    }

    private static func statsQuestions() throws {
        let stats = CallStats(pieces: [
            Segment(start: 0, end: 1, speaker: Transcriber.me, text: "Що? А де??"),
            Segment(start: 1, end: 2, speaker: Transcriber.them, text: "Чому?"),
        ], language: "uk")
        try expectEqual(stats.questionsMine, 3)
        try expectEqual(stats.questionsTheirs, 1)
    }

    private static func statsInterruptions() throws {
        let stats = CallStats(pieces: [
            Segment(start: 0, end: 5, speaker: Transcriber.them, text: "довго"),
            Segment(start: 2, end: 3, speaker: Transcriber.me, text: "врізався"),
            Segment(start: 10, end: 15, speaker: Transcriber.me, text: "мій"),
            Segment(start: 12, end: 13, speaker: Transcriber.them, text: "перебив"),
        ], language: "uk")
        try expectEqual(stats.interruptedByMe, 1)
        try expectEqual(stats.interruptedMe, 1)
    }

    private static func statsUkrainianFillers() throws {
        let stats = CallStats(pieces: [
            Segment(start: 0, end: 30, speaker: Transcriber.me, text: "ну типу короче це нормально і ну знову"),
        ], language: "uk")
        let byWord = Dictionary(uniqueKeysWithValues: stats.fillers.map { ($0.word, $0.count) })
        try expectEqual(byWord["ну"], 2)
        try expectEqual(byWord["типу"], 1)
        try expectEqual(byWord["короче"], 1)
    }

    private static func statsEnglishFillers() throws {
        let stats = CallStats(pieces: [
            Segment(start: 0, end: 30, speaker: Transcriber.me, text: "um I mean basically yes um"),
        ], language: "en")
        let byWord = Dictionary(uniqueKeysWithValues: stats.fillers.map { ($0.word, $0.count) })
        try expectEqual(byWord["um"], 2)
        try expectEqual(byWord["i mean"], 1)
    }

    private static func statsResponsePause() throws {
        let stats = CallStats(pieces: [
            Segment(start: 0, end: 1, speaker: Transcriber.them, text: "q"),
            Segment(start: 3, end: 4, speaker: Transcriber.me, text: "a"),
            Segment(start: 5, end: 6, speaker: Transcriber.them, text: "q2"),
            Segment(start: 9, end: 10, speaker: Transcriber.me, text: "a2"),
        ], language: "uk")
        try expectEqual(stats.responsePause ?? -1, 2.5, accuracy: 0.01)
    }

    private static func statsOverview() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let overview = Overview([
            CallSummary(started: now.addingTimeInterval(-3600), duration: 600, app: "Zoom",
                        stats: CallStats(pieces: [
                            Segment(start: 0, end: 100, speaker: Transcriber.me, text: "a a a"),
                            Segment(start: 0, end: 50, speaker: Transcriber.them, text: "b"),
                        ], language: "en"), names: [Transcriber.them: "Alex"]),
            CallSummary(started: now.addingTimeInterval(-7200), duration: 300, app: "Zoom",
                        stats: nil, names: [:]),
        ], period: .all, now: now)
        try expectEqual(overview.calls, 2)
        try expectEqual(overview.people.first?.id, "Alex")
    }

    // MARK: - Transcript

    private static func transcriptMerge() throws {
        let merged = Transcriber.merge([
            Segment(start: 0, end: 1, speaker: "Я", text: "Привіт"),
            Segment(start: 1.5, end: 2.5, speaker: "Я", text: "як справи"),
            Segment(start: 5, end: 6, speaker: "Співрозмовник", text: "Добре"),
        ])
        try expectEqual(merged.count, 2)
        try expectEqual(merged[0].text, "Привіт як справи")
        try expectEqual(Transcriber.merge([
            Segment(start: 0, end: 1, speaker: "Я", text: "Раз"),
            Segment(start: 4, end: 5, speaker: "Я", text: "Два"),
        ]).count, 2)
        let a = String(repeating: "а", count: 500)
        let b = String(repeating: "б", count: 400)
        try expectEqual(Transcriber.merge([
            Segment(start: 0, end: 1, speaker: "Я", text: a),
            Segment(start: 1.1, end: 2, speaker: "Я", text: b),
        ]).count, 2)
    }

    private static func transcriptText() throws {
        let meta = SessionMeta(app: "Zoom", title: "Синк", started: Date(timeIntervalSince1970: 0),
                               duration: 125, language: "uk", hasScreen: false)
        let text = Transcript.text(meta: meta, name: "Call_1970-01-01_00-00",
                                   turns: [Segment(start: 65, end: 70, speaker: "Я", text: "Поїхали")])
        try expect(text.contains("Call_1970-01-01_00-00"), "missing name")
        try expect(text.contains("[00:01:05]"), "missing timecode")
        try expect(text.contains("Поїхали"), "missing body")
        let empty = Transcript.text(meta: meta, name: "Call_x", turns: [])
        try expect(empty.contains("Мови в записі не знайшлося.") || empty.contains("No speech found"),
                   "empty transcript message")
    }

    private static func transcriptTimecode() throws {
        try expectEqual(Timecode.string(3725), "01:02:05")
        try expectEqual(Timecode.short(245), "4:05")
        try expectEqual(Timecode.short(3725), "1:02:05")
    }

    // MARK: - People

    private static func peopleDistance() throws {
        try expectEqual(Double(VoiceBook.distance([1, 0, 0], [1, 0, 0])), 0, accuracy: 0.0001)
        try expectEqual(Double(VoiceBook.distance([1, 0], [0, 1])), 1, accuracy: 0.0001)
        try expectEqual(People.spoken(in: [
            Segment(start: 0, end: 10, speaker: "A", text: "x"),
            Segment(start: 10, end: 25, speaker: "A", text: "y"),
        ])["A"]!, 25, accuracy: 0.01)
        try expect(People.sure < People.maybe, "sure < maybe")
    }

    private static func reliabilityVoiceDistanceLength() throws {
        try expectEqual(Double(VoiceBook.distance([1, 0, 0], [1, 0])), 2, accuracy: 0.0001,
                        "different lengths must not compare")
        try expectEqual(Double(VoiceBook.distance([], [])), 2, accuracy: 0.0001, "empty prints")
    }

    private static func reliabilityTrackWriteHealth() throws {
        try expect(!TrackWriteHealth.isCompromised(failureCount: 0), "zero failures ok")
        try expect(TrackWriteHealth.isCompromised(failureCount: 1), "any failure counts")
        try expect(TrackWriteHealth.isCompromised(failureCount: 12), "many failures")
    }

    private static func reliabilityIncompleteRecording() throws {
        try withDemoHome { home in
            let folder = home.appendingPathComponent("Call_test_empty", isDirectory: true)
            let layout = Layout(mediaFolder: folder)
            for url in [folder, layout.raw, layout.history] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            try expect(!IncompleteRecording.hasRealAudio(at: layout), "empty folders")
            try expect(IncompleteRecording.discardIfEmpty(layout), "should discard empty")
            try expect(!FileManager.default.fileExists(atPath: folder.path), "media gone")

            let kept = home.appendingPathComponent("Call_test_audio", isDirectory: true)
            let keptLayout = Layout(mediaFolder: kept)
            try FileManager.default.createDirectory(at: keptLayout.raw, withIntermediateDirectories: true)
            let mic = keptLayout.mic
            try Data(repeating: 1, count: IncompleteRecording.minAudioBytes).write(to: mic)
            try expect(IncompleteRecording.hasRealAudio(at: keptLayout), "mic bytes count")
            try expect(!IncompleteRecording.discardIfEmpty(keptLayout), "must not delete real audio")
            try expect(FileManager.default.fileExists(atPath: mic.path), "mic still there")
        }
    }

    private static func peopleCarryOver() throws {
        let map = People.carryOver(
            new: [
                "Співрозмовник 1": [0.02, 0.99, 0],
                "Співрозмовник 2": [0.99, 0.01, 0],
            ],
            old: [
                "Співрозмовник 1": [1, 0, 0],
                "Співрозмовник 2": [0, 1, 0],
            ]
        )
        try expectEqual(map["Співрозмовник 1"], "Співрозмовник 2")
        try expectEqual(map["Співрозмовник 2"], "Співрозмовник 1")
        try expect(People.carryOver(new: ["Співрозмовник 1": [1, 0]], old: ["Співрозмовник 1": [0, 1]]).isEmpty,
                   "far prints should not match")
    }

    private static func peopleAssignRecognize() throws {
        try withDemoHome { _ in
            let printA: [Float] = [1, 0, 0, 0]
            People.assign(call: "Call_old", label: "Співрозмовник 1", print: printA, seconds: 40, name: "Роман")
            let guesses = People.recognize(
                ["Співрозмовник 1": [0.98, 0.1, 0, 0]],
                skipping: "Call_new",
                taken: []
            )
            try expectEqual(guesses["Співрозмовник 1"]?.name, "Роман")
            try expectEqual(guesses["Співрозмовник 1"]?.sure, true)
            let blocked = People.recognize(["Співрозмовник 1": printA], skipping: "Call_new", taken: ["Роман"])
            try expect(blocked.isEmpty, "taken names must be skipped")
        }
    }

    private static func peopleForget() throws {
        try withDemoHome { _ in
            People.assign(call: "Call_x", label: "Співрозмовник 1", print: [0, 1, 0], seconds: 40, name: "Оля")
            People.assign(call: "Call_x", label: Transcriber.me, print: [1, 0, 0], seconds: 60, name: Transcriber.me)
            People.forget(call: "Call_x")
            try expect(People.load().first { $0.name == "Оля" } == nil, "Оля sample should be gone")
            try expect(!People.mine().isEmpty, "my sample should remain")
        }
    }

    /// Same path CallLibrary.deleteCall uses: forgetting one call must not wipe another.
    private static func peopleForgetKeepsUnrelated() throws {
        try withDemoHome { _ in
            People.assign(call: "Call_keep", label: "Співрозмовник 1", print: [0, 1, 0], seconds: 40, name: "Оля")
            People.assign(call: "Call_drop", label: "Співрозмовник 1", print: [1, 0, 0], seconds: 40, name: "Оля")
            People.forget(call: "Call_drop")
            let person = People.load().first { $0.name == "Оля" }
            try expectEqual(person?.samples.count, 1)
            try expectEqual(person?.samples.first?.call, "Call_keep")
        }
    }

    private static func groqNoKeyHint() throws {
        let text = GroqError.noKey.localizedDescription
        try expect(text.contains("Налаштування") || text.contains("Settings"), "points to Settings: \(text)")
        try expect(!text.contains("меню") && !text.contains("menu →"), "old menu hint: \(text)")
    }

    // MARK: - Migration

    private static func migrationMove() throws {
        try withDemoHome { home in
            let fm = FileManager.default
            let recordings = home.appendingPathComponent("Recordings", isDirectory: true)
            try fm.createDirectory(at: recordings, withIntermediateDirectories: true)
            UserDefaults.standard.set(recordings.path, forKey: "recordingsFolder")
            defer { UserDefaults.standard.removeObject(forKey: "recordingsFolder") }

            let name = "Call_2024-01-01_12-00"
            let oldRaw = home.appendingPathComponent("Calls/\(name)", isDirectory: true)
            try fm.createDirectory(at: oldRaw, withIntermediateDirectories: true)
            let meta = SessionMeta(app: "Zoom", title: nil, started: Date(timeIntervalSince1970: 1_700_000_000),
                                   duration: 60, language: "uk", hasScreen: false)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(meta).write(to: oldRaw.appendingPathComponent("meta.json"))
            let media = recordings.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: media, withIntermediateDirectories: true)
            try "hello".write(to: media.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
            try Data([0, 1, 2]).write(to: oldRaw.appendingPathComponent("mic.m4a"))

            Migration.run()
            let layout = Layout(name: name, mediaFolder: media)
            try expect(fm.fileExists(atPath: layout.meta.path), "meta missing")
            try expect(fm.fileExists(atPath: layout.transcript.path), "transcript missing")
            try expect(fm.fileExists(atPath: layout.mic.path), "mic missing")
            try expect(!fm.fileExists(atPath: home.appendingPathComponent("Calls").path), "old Calls should be gone")
            try expectEqual(try SessionMeta.load(from: layout).mediaFolder, media.path)
        }
    }

    // MARK: - AI

    private static func aiEndpoint() throws {
        try expectEqual(
            OpenAICompatible.endpoint("https://api.openai.com/v1")?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        try expectEqual(
            OpenAICompatible.endpoint("http://127.0.0.1:11434/v1/chat/completions")?.absoluteString,
            "http://127.0.0.1:11434/v1/chat/completions"
        )
        try expect(OpenAICompatible.endpoint("") == nil, "empty")
        try expect(OpenAICompatible.endpoint("ftp://host/v1") == nil, "ftp")
    }

    private static func aiUserMessage() throws {
        let message = Claude.userMessage(transcript: "Привіт", participants: "Я; Оля")
        try expect(message.contains("<transcript>"), "transcript tag")
        try expect(message.contains("Привіт"), "body")
        try expect(!AIError.badAddress("oops").localizedDescription.isEmpty, "error text")
    }

    private static func aiCost() throws {
        let report = AIReport(text: "x", model: "m", inputTokens: 1_000_000, outputTokens: 1_000_000, truncated: false)
        try expectEqual(Claude.cost(report), 24.0, accuracy: 0.0001)
    }

    // MARK: - L10n

    private static func l10nLabels() throws {
        let previous = L10n.choice
        defer { L10n.choice = previous }
        L10n.choice = .en
        try expectEqual(Labels.speaker("Я"), "Me")
        try expectEqual(Labels.speaker("Співрозмовник 2"), "Speaker 2")
        try expectEqual(Labels.app("Запис"), "Recording")
        L10n.choice = .uk
        try expectEqual(tr("Укр", "En"), "Укр")
        L10n.choice = .en
        try expectEqual(tr("Укр", "En"), "En")
        for period in Period.allCases {
            L10n.choice = .uk
            let uk = period.title
            L10n.choice = .en
            let en = period.title
            try expect(!uk.isEmpty && !en.isEmpty && uk != en, "period \(period)")
        }
    }

    private static func l10nTrSource() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // RozmovaTestSupport
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo
            .appendingPathComponent("Sources", isDirectory: true)
        let pattern = try NSRegularExpression(
            pattern: #"tr\(\s*"((?:\\.|[^"\\])*)"\s*,\s*"((?:\\.|[^"\\])*)"\s*\)"#
        )
        var checked = 0
        var empties: [String] = []
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            pattern.enumerateMatches(in: text, range: range) { match, _, _ in
                guard let match, match.numberOfRanges == 3,
                      let ukRange = Range(match.range(at: 1), in: text),
                      let enRange = Range(match.range(at: 2), in: text) else { return }
                checked += 1
                if text[ukRange].isEmpty || text[enRange].isEmpty {
                    empties.append(file.lastPathComponent)
                }
            }
        }
        try expect(checked > 50, "expected many tr() calls, got \(checked)")
        try expect(empties.isEmpty, "empty tr() in \(empties)")
    }

    // MARK: - Misc

    private static func miscUpdater() throws {
        try expect(Updater.isNewer("1.10.0", than: "1.9.1"), "1.10 > 1.9.1")
        try expect(Updater.isNewer("0.15.0", than: "0.14.0"), "0.15 > 0.14")
        try expect(!Updater.isNewer("0.15.0", than: "0.15.0"), "equal")
        try expect(Updater.isNewer("1.0.1", than: "1.0"), "patch")
        try expectEqual(CaptureSource(rawValue: "window"), CaptureSource.callWindow)
        try expectEqual(CaptureSource.display(42).rawValue, "display:42")
    }

    /// An update that is not signed with a pinned certificate is refused.
    private static func updaterSignature() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("rozmova-signature-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        let app = folder.appendingPathComponent("Rozmova.app")
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try fm.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("Contents/MacOS/Rozmova").path)
        let info: NSDictionary = ["CFBundleIdentifier": "com.slava.rozmova", "CFBundleExecutable": "Rozmova",
                                  "CFBundlePackageType": "APPL"]
        info.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        let sign = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["--force", "--sign", "-", app.path])
        sign.waitUntilExit()
        let config = Updater.Config(repo: "x/y", bundleID: "com.slava.rozmova", assetSuffix: ".dmg",
                                    releaseCertificates: [String(repeating: "0", count: 40)])
        var refused = false
        do { try Updater.requireReleaseSignature(app, config: config) } catch { refused = true }
        try expect(refused, "an ad-hoc app passed the release signature check")
    }

    /// Every failed check says why, with the status code where there is one.
    private static func updaterReasons() throws {
        let limited = Updater.reason(status: 403, rateLimitLeft: "0")
        try expect(limited != Updater.reason(status: 403, rateLimitLeft: "12"), "rate limit has its own text")
        for status in [404, 503, 418] {
            try expect(Updater.reason(status: status, rateLimitLeft: nil).contains("\(status)"), "status \(status)")
        }
        try expect(Updater.reason(for: URLError(.notConnectedToInternet)) != Updater.reason(for: URLError(.timedOut)),
                   "offline and timeout differ")
    }

    private static func miscCalendar() throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let best = CalendarEvents.best(start: start, duration: 300, among: [
            CalEvent(id: "a", title: "Brush", start: start.addingTimeInterval(-30),
                     end: start.addingTimeInterval(30), calendar: "Work", color: .black,
                     onlineLink: nil, hasAttendees: false),
            CalEvent(id: "b", title: "Meet", start: start.addingTimeInterval(-60),
                     end: start.addingTimeInterval(600), calendar: "Work", color: .black,
                     onlineLink: URL(string: "https://meet.google.com/abc-defg-hij"), hasAttendees: true),
        ])
        try expectEqual(best?.id, "b")
        try expectEqual(CalendarEvents.meetingLink(in: ["https://us02web.zoom.us/j/123"])?.host, "us02web.zoom.us")
        try expect(CalendarEvents.meetingLink(in: ["https://example.com"]) == nil, "unknown host")
        let layout = Layout(mediaFolder: URL(fileURLWithPath: "/tmp/Call_demo", isDirectory: true))
        try expectEqual(layout.name, "Call_demo")
        try expect(layout.mic.path.hasSuffix("mic.m4a"), "mic path")
    }

    private static func bookmarksNoRepeats() throws {
        try expect(Bookmarks.isNew(10, after: nil), "first mark counts")
        try expect(!Bookmarks.isNew(10.006, after: 10), "double fire is one mark")
        try expect(!Bookmarks.isNew(12, after: 10), "second press within the gap is one mark")
        try expect(Bookmarks.isNew(14, after: 10), "a later moment counts")
    }

    private static func transcribeEmptyTrack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, origin: 0)
        writer.close()
        try expect(!Transcriber.hasAudio(url), "a track with no samples is skipped")
    }

    private static func miscKnownApps() throws {
        try expect(KnownApps.resolve(bundleID: "com.apple.siri", pid: 1) == nil, "siri ignored")
        let zoom = KnownApps.resolve(bundleID: "us.zoom.xos", pid: 1)
        try expectEqual(zoom?.name, "Zoom")
        try expectEqual(zoom?.known, true)
        let chrome = KnownApps.resolve(bundleID: "com.google.Chrome.helper", pid: 1)
        try expectEqual(chrome?.name, "Chrome")
    }

    private static func tapPrefixMatching() throws {
        let processes: [(id: AudioObjectID, bundleID: String)] = [
            (1, "com.google.Chrome"),
            (2, "com.google.Chrome.helper"),
            (3, "com.google.Chrome.helper.GPU"),
            (4, "com.apple.Safari"),
            (5, "com.brave.Browser.helper"),
        ]
        let chrome = ProcessTapSelection.matching(prefix: "com.google.Chrome", processes: processes)
        try expectEqual(chrome, [1, 2, 3])
        let safari = ProcessTapSelection.matching(prefix: "com.apple.Safari", processes: processes)
        try expectEqual(safari, [4])
        try expect(ProcessTapSelection.matching(prefix: "", processes: processes).isEmpty, "empty prefix")
        try expect(ProcessTapSelection.matching(prefix: "com.operasoftware", processes: processes).isEmpty, "no match")
    }

    private static func tapFallbackDecision() throws {
        try expect(
            ProcessTapSelection.shouldFallbackToGlobal(tapSilentFor: 10, tapPeak: 0, micPeak: 0.05),
            "silent tap + mic speech"
        )
        try expect(
            !ProcessTapSelection.shouldFallbackToGlobal(tapSilentFor: 5, tapPeak: 0, micPeak: 0.05),
            "too early"
        )
        try expect(
            !ProcessTapSelection.shouldFallbackToGlobal(tapSilentFor: 10, tapPeak: 0.01, micPeak: 0.05),
            "tap has audio"
        )
        try expect(
            !ProcessTapSelection.shouldFallbackToGlobal(tapSilentFor: 10, tapPeak: 0, micPeak: 0.001),
            "mic also quiet"
        )
    }

    private static func tapHostSeconds() throws {
        var stamp = AudioTimeStamp()
        stamp.mFlags = []
        try expectEqual(ProcessTapSelection.hostSeconds(from: stamp, fallback: 42), 42, accuracy: 0.001)
        stamp.mFlags = .hostTimeValid
        stamp.mHostTime = mach_absolute_time()
        let seconds = ProcessTapSelection.hostSeconds(from: stamp, fallback: -1)
        try expect(seconds > 0, "host time should convert to positive seconds, got \(seconds)")
    }

    // MARK: - Bookmarks / export

    private static func bookmarksTurnIndex() throws {
        let turns = [
            Segment(start: 0, end: 5, speaker: "Я", text: "Привіт"),
            Segment(start: 6, end: 12, speaker: "Співрозмовник 1", text: "Бюджет"),
        ]
        try expectEqual(Bookmarks.turnIndex(at: 7, in: turns), 1)
        try expectEqual(Bookmarks.highlights(turns: turns, bookmarks: [7]), Set([1]))
        let passages = Bookmarks.passages(bookmarks: [7], turns: turns, nameOf: { $0 })
        try expect(passages.first?.contains("Бюджет") == true, "passage text")
    }

    private static func bookmarksPromptBlock() throws {
        try expect(Bookmarks.promptBlock(passages: []).isEmpty, "empty")
        let block = Bookmarks.promptBlock(passages: ["[00:00:07] Олена: бюджет"])
        try expect(block.contains("<important_moments>"), "tag")
        try expect(block.contains("бюджет"), "passage")
    }

    private static func exportWrapSubtitle() throws {
        let short = CallExport.wrapSubtitle("Hello world")
        try expect(!short.contains("\n") || short.split(separator: "\n").count <= 2, "at most 2 lines")
        let blocks = CallExport.cueTexts(from: String(repeating: "word ", count: 40))
        try expect(blocks.count >= 2, "long text → several cues")
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false)
            try expect(lines.count <= 2, "max 2 lines per cue")
            for line in lines {
                try expect(line.count <= CallExport.subtitleLineLimit, "line too long: \(line.count)")
            }
        }
    }

    private static func exportLongTurnCues() throws {
        let words = (0..<80).map { "слово\($0)" }.joined(separator: " ")
        let turns = [
            Segment(start: 0, end: 20, speaker: "Я", text: words),
            Segment(start: 20, end: 25, speaker: "Співрозмовник 1", text: "коротко"),
        ]
        let cues = CallExport.subtitleCues(turns: turns, nameOf: { $0 })
        try expect(cues.count > 1, "long turn splits")
        let joined = cues.map { $0.text.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " ")
        for token in ["слово0", "слово40", "слово79"] {
            try expect(joined.contains(token), "lost \(token)")
        }
        for i in 0..<cues.count {
            try expect(cues[i].end > cues[i].start, "positive duration at \(i)")
            if i + 1 < cues.count {
                try expect(cues[i].end <= cues[i + 1].start + 0.001, "overlap at \(i)")
            }
        }
        try expect(cues.last!.end <= 25 + 0.001, "clamped before/at next content end")
        // First turn cues must not spill into the next turn's start.
        let firstTurnCues = cues.filter { $0.start < 20 }
        try expect(firstTurnCues.allSatisfy { $0.end <= 20 + 0.001 }, "first turn clamped to 20")
    }

    private static func exportVttEscape() throws {
        try expectEqual(CallExport.escapeVTT("a & b <c> --> d"), "a &amp; b &lt;c&gt; → d")
        let vtt = CallExport.vtt(
            turns: [Segment(start: 0, end: 2, speaker: "Я", text: "A & B --> C")],
            nameOf: { $0 }
        )
        try expect(vtt.contains("&amp;"), "escaped amp in body")
        try expect(!vtt.contains("B --> C"), "arrow must not appear as --> in cue text")
    }

    private static func exportSrtVttTimes() throws {
        try expectEqual(CallExport.srtTime(3661.5), "01:01:01,500")
        try expectEqual(CallExport.vttTime(3661.5), "01:01:01.500")
        let cues = CallExport.subtitleCues(
            turns: [Segment(start: 1, end: 3, speaker: "Я", text: "Hi")],
            nameOf: { $0 }
        )
        try expectEqual(cues.count, 1)
        let srt = CallExport.srt(turns: [Segment(start: 1, end: 3, speaker: "Я", text: "Hi")], nameOf: { $0 })
        try expect(srt.contains("-->"), "srt arrow")
        let vtt = CallExport.vtt(turns: [Segment(start: 1, end: 3, speaker: "Я", text: "Hi")], nameOf: { $0 })
        try expect(vtt.hasPrefix("WEBVTT"), "vtt header")
    }

    private static func exportMarkdown() throws {
        let meta = SessionMeta(app: "Zoom", title: "Sync", started: Date(timeIntervalSince1970: 1_700_000_000),
                               duration: 120, language: "uk", hasScreen: false, bookmarks: [10])
        let call = CallRecord(id: "Call_test", meta: meta, pieces: [
            Segment(start: 0, end: 5, speaker: "Я", text: "Привіт"),
        ])
        let md = CallExport.markdown(call: call, summary: "Коротко")
        try expect(md.contains("# "), "title")
        try expect(md.contains("Привіт"), "transcript")
        try expect(md.contains("00:00:10") || md.contains("Важлив") || md.contains("Important"), "bookmarks")
    }

    private static func appleChunk() throws {
        try expectEqual(AppleOnDevice.chunk("hello", size: 100), ["hello"])
        let long = String(repeating: "line\n", count: 2_000)
        let parts = AppleOnDevice.chunk(long, size: AppleOnDevice.chunkCharacters)
        try expect(parts.count > 1, "should split long text")
        try expect(parts.allSatisfy { $0.count <= AppleOnDevice.chunkCharacters }, "each chunk within size")
        try expectEqual(AppleOnDevice.chunkCharacters, 2_500)
    }

    private static func appleUkrainianGate() throws {
        // Honest finding from device probe: uk not supported on current FM languages.
        // When framework/model missing, supportsUkrainian() is false → warning for uk transcripts.
        let warn = AppleOnDevice.ukrainianWarning(forTranscriptLanguage: "uk")
        try expect(warn != nil, "uk transcripts must show the language caveat")
        try expect(AppleOnDevice.ukrainianWarning(forTranscriptLanguage: "en") == nil, "en needs no uk caveat")
    }

    private static func remindersParseTasks() throws {
        let json = #"[{"who":"Олена","what":"надіслати бюджет","due":"2026-12-15"},{"who":"","what":"","due":null}]"#
        let tasks = RemindersExport.parseTasks(from: json)
        try expectEqual(tasks.count, 1)
        try expectEqual(tasks[0].who, "Олена")
        try expect(tasks[0].what.contains("бюджет"), "what")
        try expect(tasks[0].due != nil, "due parsed")
    }

    private static func remindersParseDueDate() throws {
        let due = RemindersExport.parseDueDate("2026-12-15")
        try expect(due != nil, "parsed")
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due!)
        try expectEqual(parts.year, 2026)
        try expectEqual(parts.month, 12)
        try expectEqual(parts.day, 15)
        try expectEqual(parts.hour, 0)
        try expectEqual(parts.minute, 0)
        // Not UTC midnight shifted into another local day for typical time zones.
        try expect(RemindersExport.parseDueDate("not-a-date") == nil, "bad")
    }

    private static func askRetrieve() throws {
        let meta = SessionMeta(app: "Zoom", title: "Бюджет з Оленою", started: Date(),
                               duration: 60, language: "uk", hasScreen: false)
        let call = CallRecord(id: "Call_ask", meta: meta, pieces: [
            Segment(start: 0, end: 5, speaker: "Я", text: "Давай про бюджет"),
            Segment(start: 5, end: 12, speaker: "Співрозмовник 1", text: "Ок, надішлю таблицю"),
        ])
        let hits = AskCalls.retrieve(query: "бюджет Олена", calls: [call])
        try expect(!hits.isEmpty, "should find budget talk")
        try expect(AskCalls.tokenize("a b").count == 0 || AskCalls.tokenize("ab cd").count == 2, "tokenize")
    }

    private static func askPromptNumbers() throws {
        let previous = L10n.previewLanguage
        defer { L10n.previewLanguage = previous }
        let hits = [
            AskCalls.Hit(callID: "a", callTitle: "План", start: 12, speaker: "Олена", text: "три ставки", score: 2),
            AskCalls.Hit(callID: "b", callTitle: "Демо", start: 0, speaker: "Звіт", text: "без прайсу", score: 1, isReport: true),
        ]
        L10n.previewLanguage = .uk
        let prompt = AskCalls.prompt(query: "бюджет", hits: hits)
        try expect(prompt.contains("[1] План · 00:00:12 · Олена: три ставки"), "first passage numbered")
        try expect(prompt.contains("[2] Демо · звіт · Звіт: без прайсу"), "report numbered")
        try expect(prompt.contains("Назву дзвінка в тексті не пиши"), "instruction")
        try expect(!prompt.contains("назва дзвінка й час"), "old citation instruction is gone")
        let follow = AskCalls.prompt(query: "а ціни?", hits: hits,
                                     earlier: AskCalls.Earlier(question: "бюджет", answer: String(repeating: "б", count: 800)))
        try expect(follow.contains("Попереднє питання: бюджет"), "follow-up keeps the question")
        try expect(follow.contains("…"), "long previous answer is clipped")
        try expect(follow.contains("лише цих уривків"), "numbers stay tied to the new passages")
        L10n.previewLanguage = .en
        let english = AskCalls.prompt(query: "budget", hits: hits)
        try expect(english.contains("Do not write the call title"), "english instruction")
        try expect(english.contains("[2] Демо · report"), "english report label")
    }

    private static func askCiteMarkers() throws {
        let hits = [
            AskCalls.Hit(callID: "a", callTitle: "План кварталу", start: 40, speaker: "Олена", text: "ставки", score: 1),
            AskCalls.Hit(callID: "a", callTitle: "План кварталу", start: 380, speaker: "Марко", text: "таблиця", score: 1),
        ]
        let parsed = AnswerCite.pieces(in: "Три ставки [1] і таблиця [2].", hits: hits)
        try expectEqual(parsed, [
            .text("Три ставки "), .marker(1), .text(" і таблиця "), .marker(2), .text("."),
        ])
        let pair = AnswerCite.pieces(in: "Разом [1, 2] кінець", hits: hits)
        try expectEqual(pair, [.text("Разом "), .marker(1), .marker(2), .text(" кінець")])
        let broken = AnswerCite.pieces(in: "Дивно [99] і [1, 9].", hits: hits)
        try expectEqual(broken, [.text("Дивно [99] і [1, 9].")])
        let legacy = AnswerCite.pieces(in: "Було [\(hits[0].source)] далі.", hits: hits)
        try expectEqual(legacy, [.text("Було "), .marker(1), .text(" далі.")])
        let unknown = AnswerCite.pieces(in: "Залишаємо [не джерело] як є.", hits: hits)
        try expectEqual(unknown, [.text("Залишаємо [не джерело] як є.")])
        try expectEqual(AnswerCite.normalized("Було [\(hits[0].source)] далі.", hits: hits), "Було [1] далі.")
    }

    private static func askSourceGroups() throws {
        let plan = AskCalls.Hit(callID: "plan", callTitle: "План", start: 380, speaker: "Марко", text: "пізніше", score: 1)
        let early = AskCalls.Hit(callID: "plan", callTitle: "План", start: 40, speaker: "Олена", text: "раніше", score: 2)
        let report = AskCalls.Hit(callID: "plan", callTitle: "План", start: 0, speaker: "Звіт", text: "звіт", score: 3, isReport: true)
        let other = AskCalls.Hit(callID: "sync", callTitle: "Синк", start: 10, speaker: "Андрій", text: "ціни", score: 1)
        let groups = AskSources.groups(hits: [plan, other, early, report]) { _ in "8 груд." }
        try expectEqual(groups.map(\.callID), ["plan", "sync"])
        try expectEqual(groups[0].passages.map(\.number), [1, 3, 4])
        try expectEqual(groups[0].date, "8 груд.")
    }

    private static func bookmarksClusters() throws {
        let turns = [
            Segment(start: 40, end: 90, speaker: "Співрозмовник 1", text: "Я б не чіпала фонд оплати цього кварталу зовсім"),
            Segment(start: 200, end: 240, speaker: "Я", text: "Зафіксуймо найм"),
        ]
        let clusters = Bookmarks.clusters(marks: [70, 40, 55, 200], turns: turns) { $0 }
        try expectEqual(clusters.count, 2)
        try expectEqual(clusters[0].marks, [40, 55, 70])
        try expectEqual(clusters[0].speaker, "Співрозмовник 1")
        try expect(clusters[0].preview.hasPrefix("Я б не чіпала"), "preview is the turn under the first mark")
        try expectEqual(clusters[1].marks, [200])
        try expectEqual(Bookmarks.firstWords("один два три", limit: 2), "один два…")
    }

    private static func askFitPassages() throws {
        let hits = (0..<20).map { i in
            AskCalls.Hit(callID: "c", callTitle: "Call", start: Double(i), speaker: "Я",
                         text: String(repeating: "x", count: 200), score: Double(20 - i))
        }
        let packed = AppleOnDevice.fitPassages(hits, budget: 500)
        try expect(!packed.isEmpty, "at least one")
        try expect(packed.count < hits.count, "budget trims")
        let used = packed.map { "[\($0.callTitle)] \($0.text)" }.joined().count
        try expect(used <= 500 + 100, "roughly within budget")
    }

    private static func aiUserMessageBlankLine() throws {
        let message = Claude.userMessage(transcript: "Hi", participants: "Me")
        try expect(message.contains("</transcript>\n\n"), "blank line before write-report instruction")
        try expect(message.contains("Напиши звіт") || message.contains("Write the report"), "tail present")
        let withMoments = Claude.userMessage(transcript: "Hi", participants: "Me",
                                             importantMoments: "\n\n<important_moments>\nx\n</important_moments>\n")
        try expect(withMoments.contains("<important_moments>"), "moments kept")
        try expect(withMoments.contains("Напиши звіт") || withMoments.contains("Write the report"), "tail after moments")
    }
}
