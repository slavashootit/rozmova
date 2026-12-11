import AppKit
import Charts
import SwiftUI

// MARK: - Analysis

/// The model's report on the call, split into cards at its own headings.
struct AnalysisTab: View {
    let call: CallRecord
    @ObservedObject var library: CallLibrary
    @ObservedObject private var analyst = Analyst.shared

    var body: some View {
        let layout = call.layout
        let running = analyst.running.contains(call.id)
        // `version` changes after every finished report, so the file is read again.
        let report = analyst.version >= 0 ? Analyst.load(layout) : nil
        Group {
            if running {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(tr("\(AIProvider.current.name) читає розшифровку й пише звіт. Для години розмови це зазвичай кілька хвилин.",
                            "\(AIProvider.current.name) is reading the transcript and writing the report. An hour of talk usually takes a few minutes."))
                        .font(DS.font(13)).foregroundStyle(DS.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let report {
                ready(report)
            } else {
                empty
            }
        }
    }

    private func ready(_ report: String) -> some View {
        let sections = ReportSections(report)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let error = analyst.errors[call.id] {
                    Label(error, systemImage: "exclamationmark.triangle").font(DS.font(12)).foregroundStyle(DS.warning)
                }
                card(tr("Підсумок", "Summary"), text: sections.summary) {
                    Button(tr("Скопіювати", "Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report, forType: .string)
                    }
                    Button(tr("Відкрити .md", "Open .md")) { NSWorkspace.shared.open(Analyst.file(call.layout)) }
                    if AIProvider.current.isReady {
                        Button(tr("Зробити заново", "Redo")) { Task { await analyst.run(call.layout) } }
                    }
                }
                if !sections.tasks.isEmpty {
                    card(tr("Хто що робить", "Who does what"), text: sections.tasks) {
                        Button(tr("Додати в Нагадування", "Add to Reminders")) { library.prepareReminders(for: call) }
                    }
                }
                if !sections.questions.isEmpty {
                    card(tr("Відкриті питання", "Open questions"), text: sections.questions) { EmptyView() }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
        }
    }

    private func card<Buttons: View>(_ title: String, text: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        let actions = HStack(spacing: 8) { buttons() }.buttonStyle(DSButtonStyle(height: 36))
        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).font(DS.title(15)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    actions
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(DS.title(15)).accessibilityAddTraits(.isHeader)
                    actions
                }
            }
            MarkdownBlocks(text: text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .card()
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass").font(.system(size: 30)).foregroundStyle(DS.tertiary)
            if call.pieces.isEmpty {
                Text(tr("Немає розшифровки, тож аналізувати нічого.", "No transcript, so there is nothing to analyze.")).foregroundStyle(DS.secondary)
            } else if !AIProvider.current.isReady {
                Text(AIProvider.current.setupHint)
                    .foregroundStyle(DS.secondary).multilineTextAlignment(.center)
                if AIProvider.current == .apple, let url = AppleOnDevice.availability.settingsURL {
                    Button(tr("Відкрити System Settings", "Open System Settings")) { NSWorkspace.shared.open(url) }
                        .buttonStyle(.ds)
                }
            } else {
                Text(tr("Докладний звіт про дзвінок: усі обговорені питання, домовленості, хто що робить.",
                        "A detailed call report: every topic discussed, agreements, who does what."))
                    .foregroundStyle(DS.secondary).multilineTextAlignment(.center)
                if let warn = AppleOnDevice.ukrainianWarning(forTranscriptLanguage: call.meta.language),
                   AIProvider.current == .apple {
                    Text(warn).font(DS.font(12)).foregroundStyle(DS.warning).multilineTextAlignment(.center)
                }
                Button(tr("Зробити звіт", "Create Report")) { Task { await analyst.run(call.layout) } }
                    .buttonStyle(.dsPrimary)
            }
            if let error = analyst.errors[call.id] {
                Text(error).font(DS.font(12)).foregroundStyle(DS.warning).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The report's "who does what" and "open questions" blocks, and everything else as the summary.
/// A heading is a `#` line or a line that is bold from end to end; anything unknown stays in
/// the summary, so no text is ever dropped.
struct ReportSections {
    private(set) var summary = ""
    private(set) var tasks = ""
    private(set) var questions = ""

    init(_ report: String) {
        var parts: [[String]] = [[], [], []]
        var current = 0
        for line in report.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isHeading = trimmed.hasPrefix("#") || (trimmed.hasPrefix("**") && trimmed.hasSuffix("**") && trimmed.count > 4)
            if isHeading {
                let name = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "#*:. "))
                if ["Хто що робить", "Who does what"].contains(name) { current = 1; continue }
                if ["Відкриті питання", "Open questions"].contains(name) { current = 2; continue }
                current = 0
                if ["Підсумок", "Summary"].contains(name) { continue }
            }
            parts[current].append(line)
        }
        let joined = parts.map { $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        (summary, tasks, questions) = (joined[0], joined[1], joined[2])
    }
}

/// Just enough Markdown for the report: headings, bullets, paragraphs, inline bold/italic.
struct MarkdownBlocks: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                line(raw)
            }
        }
    }

    @ViewBuilder
    private func line(_ raw: String) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let indent = CGFloat(raw.prefix(while: { $0 == " " }).count / 2) * 16
        if trimmed.isEmpty {
            Color.clear.frame(height: 2)
        } else if trimmed == "---" {
            Divider().padding(.vertical, 4)
        } else if trimmed.hasPrefix("### ") {
            inline(String(trimmed.dropFirst(4))).font(DS.font(14, .semibold)).padding(.top, 4)
        } else if trimmed.hasPrefix("## ") {
            inline(String(trimmed.dropFirst(3))).font(DS.title(15)).padding(.top, 8)
        } else if trimmed.hasPrefix("# ") {
            inline(String(trimmed.dropFirst(2))).font(DS.title(18)).padding(.top, 12)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(DS.accent)
                inline(String(trimmed.dropFirst(2)))
            }
            .padding(.leading, indent)
        } else if let item = Self.numberedItem(trimmed) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.0)
                    .font(DS.mono(13))
                    .foregroundStyle(DS.tertiary)
                    .frame(width: 22, alignment: .trailing)
                inline(item.1)
            }
            .padding(.leading, indent)
        } else {
            inline(trimmed).padding(.leading, indent)
        }
    }

    private static func numberedItem(_ trimmed: String) -> (String, String)? {
        guard let dot = trimmed.firstIndex(of: ".") else { return nil }
        let label = trimmed[..<dot]
        guard !label.isEmpty, label.allSatisfy(\.isNumber), label.count <= 3 else { return nil }
        let rest = trimmed[trimmed.index(after: dot)...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }
        return (String(label), rest)
    }

    private func inline(_ string: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: string, options: options) {
            return Text(attributed)
        }
        return Text(string)
    }
}

// MARK: - Statistics

struct StatsTab: View {
    let call: CallRecord

    private var noData: String { tr("немає даних", "no data") }

    var body: some View {
        if let stats = call.stats {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    shares(stats)
                    tiles(stats)
                    if stats.pace.count > 1 { pace(stats) }
                }
                .padding(.bottom, 8)
            }
        } else {
            Text(tr("Статистика є лише для дзвінків, розшифрованих новою версією. Меню «⋯» → «Розшифрувати заново», поки технічні файли ще не очищені.",
                    "Statistics exist only for calls transcribed by the new version. Use “⋯” → “Transcribe Again” while the technical files are still there."))
                .foregroundStyle(DS.secondary)
        }
    }

    private func shares(_ stats: CallStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Хто скільки говорив", "Who talked how much")).font(DS.title(15))
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(stats.shares) { share in
                        Rectangle()
                            .fill(call.color(of: share.id))
                            .frame(width: max(2, (geometry.size.width - CGFloat(stats.shares.count) * 2) * CGFloat(share.fraction)))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)
            ForEach(stats.shares) { share in
                HStack(spacing: 8) {
                    Circle().fill(call.color(of: share.id)).frame(width: 8, height: 8)
                    Text(call.name(of: share.id))
                    Spacer()
                    Text("\(Int((share.fraction * 100).rounded()))% · \(Format.minutes(share.seconds))")
                        .font(DS.mono()).foregroundStyle(DS.secondary)
                }
            }
        }
        .padding(18)
        .card()
    }

    private func tiles(_ stats: CallStats) -> some View {
        let range = CallStats.paceRange
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14, alignment: .top)], spacing: 14) {
            tile(tr("Темп", "Pace"), value: stats.myPace.map { tr("\($0) сл/хв", "\($0) wpm") },
                 note: tr("комфортно", "comfortable") + " \(Int(range.lowerBound))–\(Int(range.upperBound))") {
                if let pace = stats.myPace {
                    NormScale(value: Double(pace), range: range, limit: 200)
                }
            }
            tile(tr("Запитання", "Questions"), value: "\(stats.questionsMine) / \(stats.questionsTheirs)",
                 note: tr("ти поставив / тобі", "you asked / asked you")) { EmptyView() }
            tile(tr("Перебивання", "Interruptions"), value: "\(stats.interruptedByMe) / \(stats.interruptedMe)",
                 note: tr("ти перебив / тебе", "by you / of you")) { EmptyView() }
            tile(tr("Пауза перед відповіддю", "Pause before reply"),
                 value: stats.responsePause.map { String(format: tr("%.1f с", "%.1f s"), $0) },
                 note: tr("в середньому", "on average")) { EmptyView() }
            tile(tr("Найдовший монолог", "Longest monologue"),
                 value: stats.longest.map { Format.minutes($0.seconds) },
                 note: stats.longest.map { "\(call.name(of: $0.speaker)), " + tr("з", "from") + " \(Timecode.string($0.start))" } ?? "") { EmptyView() }
            tile(tr("Слова-паразити", "Filler words"), value: "\(stats.fillers.reduce(0) { $0 + $1.count })",
                 note: stats.fillers.prefix(3).map { tr("«\($0.word)»", "“\($0.word)”") + " \($0.count)" }.joined(separator: ", ")) { EmptyView() }
        }
    }

    private func tile<Extra: View>(_ title: String, value: String?, note: String, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(DS.font(12)).foregroundStyle(DS.secondary).lineLimit(1)
            Text(value ?? noData)
                .font(DS.title(value == nil ? 16 : 24))
                .monospacedDigit()
                .foregroundStyle(value == nil ? DS.tertiary : DS.text)
                .frame(minHeight: 30, alignment: .leading)
            if !note.isEmpty {
                Text(note).font(DS.font(12)).foregroundStyle(DS.tertiary).lineLimit(2)
            }
            extra()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .card()
    }

    private func pace(_ stats: CallStats) -> some View {
        let outside = stats.pace.filter { !CallStats.paceRange.contains($0.wpm) }
        return VStack(alignment: .leading, spacing: 10) {
            Text(tr("Твій темп по хвилинах", "Your pace by minute")).font(DS.title(15))
            Chart {
                RectangleMark(yStart: .value("", CallStats.paceRange.lowerBound), yEnd: .value("", CallStats.paceRange.upperBound))
                    .foregroundStyle(DS.accent.opacity(0.08))
                ForEach(stats.pace) { point in
                    LineMark(x: .value(tr("Хвилина", "Minute"), point.minute), y: .value(tr("Слів за хвилину", "Words per minute"), point.wpm))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(DS.accent)
                    PointMark(x: .value(tr("Хвилина", "Minute"), point.minute), y: .value(tr("Слів за хвилину", "Words per minute"), point.wpm))
                        .foregroundStyle(CallStats.paceRange.contains(point.wpm) ? DS.accent : DS.warning)
                }
            }
            .chartXAxisLabel(tr("хвилина дзвінка", "minute of the call"))
            .frame(height: 180)
            if !outside.isEmpty {
                Text(tr("Поза комфортним темпом: ", "Outside the comfortable pace: ") + outside.prefix(12)
                    .map { tr("\($0.minute) хв — \(Int($0.wpm))", "min \($0.minute): \(Int($0.wpm))") }.joined(separator: ", "))
                    .font(DS.font(12))
                    .foregroundStyle(DS.secondary)
            }
        }
        .padding(18)
        .card()
    }
}

/// A short scale from zero to `limit` with the norm shaded and the value marked.
struct NormScale: View {
    let value: Double
    let range: ClosedRange<Double>
    let limit: Double

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { box in
                let x = { (v: Double) in box.size.width * CGFloat(min(max(v / limit, 0), 1)) }
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.active).frame(height: 6)
                    Capsule().fill(DS.accent.opacity(0.4))
                        .frame(width: x(range.upperBound) - x(range.lowerBound), height: 6)
                        .offset(x: x(range.lowerBound))
                    Capsule().fill(DS.text).frame(width: 7, height: 14).offset(x: x(value) - 3.5)
                }
                .frame(height: 14)
            }
            .frame(height: 14)
            GeometryReader { box in
                let middle = box.size.width * CGFloat((range.lowerBound + range.upperBound) / 2 / limit)
                ZStack(alignment: .topLeading) {
                    Text("0")
                    Text("\(Int(limit))").frame(maxWidth: .infinity, alignment: .trailing)
                    Text("\(Int(range.lowerBound))–\(Int(range.upperBound))")
                        .foregroundStyle(DS.accent)
                        .fixedSize()
                        .position(x: middle, y: 8)
                }
                .font(DS.mono())
                .foregroundStyle(DS.tertiary)
            }
            .frame(height: 16)
        }
        .accessibilityElement()
        .accessibilityLabel(tr("Значення \(Int(value)), норма \(Int(range.lowerBound))–\(Int(range.upperBound))",
                               "Value \(Int(value)), norm \(Int(range.lowerBound))–\(Int(range.upperBound))"))
    }
}

// MARK: - Participants

struct ParticipantsTab: View {
    let call: CallRecord
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel
    /// The speaker whose name field has the keyboard.
    @FocusState private var editing: String?

    /// Where this voice speaks longest: the best few seconds to recognize it by.
    private func longest(of speaker: String) -> Double? {
        call.turns.filter { $0.speaker == speaker }.max { ($0.end - $0.start) < ($1.end - $1.start) }?.start
    }

    /// An earlier voice of this call that already carries the same name.
    private func twin(of speaker: String) -> String? {
        let name = call.meta.speakerNames?[speaker] ?? ""
        guard !name.isEmpty, speaker != Transcriber.me else { return nil }
        return call.speakers.prefix { $0 != speaker }
            .first { $0 != Transcriber.me && call.meta.speakerNames?[$0] == name }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(call.speakers, id: \.self) { row($0) }
                Text(tr("Імена потрапляють у розшифровку цього дзвінка, у .txt і в «Огляд» → «Люди». Rozmova запам'ятовує голоси, які ти назвав або підтвердив, і підписує їх у наступних дзвінках лише тоді, коли певна. Якщо голос лише схожий — запропонує ім'я, а незнайомий лишить без імені.",
                        "Names go into this call's transcript, the .txt and “Overview” → “People”. Rozmova remembers voices you named or confirmed and names them in later calls only when sure. A similar voice gets a suggestion; an unknown one stays unnamed."))
                    .font(DS.font(12))
                    .foregroundStyle(DS.tertiary)
                    .padding(.top, 4)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
        }
    }

    private func status(_ speaker: String) -> String {
        if speaker == Transcriber.me { return tr("Це ти", "This is you") }
        if (call.meta.recognized ?? []).contains(speaker) { return tr("Впізнано за голосом", "Recognized by voice") }
        if library.people.contains(where: { $0.samples.contains { $0.call == call.id && $0.label == speaker } }) {
            return tr("Голос запам'ятовано", "Voice remembered")
        }
        return (call.meta.speakerNames?[speaker] ?? "").isEmpty ? tr("Голос без імені", "Unnamed voice") : tr("Названо", "Named")
    }

    private func row(_ speaker: String) -> some View {
        let unnamed = speaker != Transcriber.me && (call.meta.speakerNames?[speaker] ?? "").isEmpty
        let guess = unnamed ? call.meta.suggested?[speaker] : nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Avatar(name: call.name(of: speaker), color: call.color(of: speaker), size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    TextField("", text: Binding(
                        get: { call.meta.speakerNames?[speaker] ?? "" },
                        set: { library.rename(speaker, to: $0, in: call.id) }
                    ), prompt: Text(Labels.speaker(speaker)).foregroundStyle(speaker == Transcriber.me ? DS.text : DS.secondary))
                        .textFieldStyle(.plain)
                        .font(DS.font(14, .semibold))
                        .focused($editing, equals: speaker)
                        .accessibilityLabel(tr("Ім'я: \(Labels.speaker(speaker))", "Name: \(Labels.speaker(speaker))"))
                    Text(status(speaker)).font(DS.font(12)).foregroundStyle(DS.secondary)
                }
                if speaker != Transcriber.me {
                    let ideas = library.nameIdeas(for: call)
                    if !ideas.isEmpty, unnamed {
                        Menu {
                            ForEach(ideas, id: \.self) { name in
                                Button(name) { library.rename(speaker, to: name, in: call.id) }
                            }
                        } label: {
                            MenuFace { Image(systemName: "person.crop.circle.badge.plus") }
                        }
                        .dsMenu()
                        .help(tr("Обрати з учасників зустрічі та вже знайомих людей", "Pick from meeting guests and people you know"))
                        .accessibilityLabel(tr("Обрати ім'я", "Pick a name"))
                    }
                }
                if let twin = twin(of: speaker) {
                    Button(tr("Це одна людина — об'єднати", "Same person: merge")) { library.merge(speaker, into: twin, in: call.id) }
                        .buttonStyle(.ds)
                        .help(tr("Усе сказане цим голосом перейде до «\(call.name(of: twin))» вище: одна людина, один рядок.", "Everything this voice said moves to “\(call.name(of: twin))” above: one person, one row."))
                } else if (call.meta.recognized ?? []).contains(speaker) {
                    Button(tr("Так, це вони", "Yes, that's right")) { library.confirm(speaker, in: call.id) }
                        .buttonStyle(.ds)
                        .help(tr("Підтвердити: цей запис голосу допоможе впізнавати людину надалі. Якщо не так — просто виправ ім'я.", "Confirm: this voice sample will help recognize them later. If wrong, just fix the name."))
                }
                if player.url != nil, let start = longest(of: speaker) {
                    Button { player.sample(from: start) } label: {
                        Image(systemName: "play.fill")
                            .foregroundStyle(DS.accent)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().strokeBorder(DS.borderStrong))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("Послухати кілька секунд цього голосу", "Play a few seconds of this voice"))
                    .accessibilityLabel(tr("Послухати \(call.name(of: speaker))", "Play \(call.name(of: speaker))"))
                }
            }
            if let guess {
                HStack(spacing: 8) {
                    Text(tr("Схожий на «\(guess)». Підтвердити?", "Sounds like “\(guess)”. Confirm?"))
                        .font(DS.font(13))
                    Spacer(minLength: 8)
                    Button(tr("Так, це \(guess)", "Yes, it's \(guess)")) { library.confirm(speaker, in: call.id) }
                        .buttonStyle(DSButtonStyle(kind: .primary, height: 36))
                    Button(tr("Інше ім'я…", "Another name…")) { editing = speaker }
                        .buttonStyle(DSButtonStyle(height: 36))
                }
                .padding(12)
                .card(radius: 12, fill: DS.warning.opacity(0.06), border: DS.warning.opacity(0.3))
            }
        }
        .padding(14)
        .card()
    }
}
