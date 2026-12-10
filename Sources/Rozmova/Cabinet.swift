import AppKit
import AVKit
import Charts
import SwiftUI

/// "Мої дзвінки": every call with its transcript, player and statistics.
/// No @State anywhere: the Command Line Tools lack the SwiftUI macro plugin it needs.
@MainActor
final class CabinetWindowController {
    let library = CallLibrary()
    let player = PlayerModel()
    private var window: NSWindow?

    func show(callID: String? = nil) {
        library.reload()
        if let callID {
            library.selection = callID
        }
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = tr("Мої дзвінки", "My Calls")
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("Cabinet")
            window.contentView = NSHostingView(rootView: CabinetView(library: library, player: player))
            window.center()
            self.window = window
        }
        if let window { DockPresence.show(window) }
    }

    /// After the interface language changed: new title and views, same place.
    func relocalize() {
        library.reload()
        guard let window else { return }
        let frame = window.frame
        window.title = tr("Мої дзвінки", "My Calls")
        window.contentView = NSHostingView(rootView: CabinetView(library: library, player: player))
        window.setFrame(frame, display: true)
    }

    /// After a new transcript: refresh if the window is open.
    func refresh() {
        if window?.isVisible == true {
            library.reload()
        }
    }
}

enum CabinetTab: Hashable {
    case transcript, analysis, stats, people
}

/// One AVPlayer for the selected call; clicking a line seeks it.
@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published var tab = CabinetTab.transcript
    @Published private(set) var url: URL?

    /// A passage to show once `load` runs. Opening the same call seeks without reloading.
    var cue: Double?
    /// A moment whose replica the transcript should scroll to.
    @Published var reveal: Double?

    func load(_ url: URL?) {
        if url != self.url {
            player.pause()
            self.url = url
            player.replaceCurrentItem(with: url.map { AVPlayerItem(url: $0) })
        }
        if let cue {
            let seconds = cue
            self.cue = nil
            seek(to: seconds)
        }
    }

    /// Moves to a moment without starting playback (a search match).
    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    /// Counts playbacks, so a short sample does not pause something started after it.
    private var playback = 0

    func play(from seconds: Double) {
        playback += 1
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        player.play()
    }

    /// A few seconds of a voice, to hear who it is.
    func sample(from seconds: Double) {
        play(from: seconds)
        let mine = playback
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.playback == mine else { return }
            self.player.pause()
        }
    }
}

struct CabinetView: View {
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel

    var body: some View {
        NavigationSplitView {
            CallList(library: library)
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 400)
        } detail: {
            Group {
                if let call = library.selected {
                    CallDetail(call: call, library: library, player: player)
                } else if library.selection == CallLibrary.calendarID {
                    CalendarView(library: library, events: CalendarEvents.shared)
                } else if library.selection == CallLibrary.askID {
                    AskPage(library: library, player: player)
                } else if library.selection == CallLibrary.peopleID {
                    PeoplePage(library: library, player: player)
                } else {
                    OverviewView(library: library)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 960, minHeight: 600)
        .tint(Theme.accent)
        .environment(\.locale, L10n.locale)
    }
}

// MARK: - Sidebar

private struct CallList: View {
    @ObservedObject var library: CallLibrary

    var body: some View {
        List(selection: Binding(
            get: { library.selection },
            set: { newValue in
                if newValue == CallLibrary.askID {
                    library.openAskPage()
                } else {
                    library.selection = newValue
                }
            }
        )) {
            if library.processing > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(tr("Розшифровую запис…", "Transcribing…")).font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            Label(tr("Огляд", "Overview"), systemImage: "chart.bar.xaxis")
                .tag(CallLibrary.overviewID)
            Label(tr("Календар", "Calendar"), systemImage: "calendar")
                .tag(CallLibrary.calendarID)
            Label(tr("Люди", "People"), systemImage: "person.2")
                .tag(CallLibrary.peopleID)
            Label(tr("Спитай дзвінки", "Ask your calls"), systemImage: "sparkle.magnifyingglass")
                .tag(CallLibrary.askID)
                .accessibilityHint(tr("Відкрити сторінку питання", "Open the question page"))
            ForEach(library.weeks) { week in
                Section(week.id) {
                    ForEach(week.calls) { call in
                        CallRow(call: call, snippet: library.snippet(for: call))
                    }
                }
            }
            if library.query.trimmingCharacters(in: .whitespaces).isEmpty, !library.shortCalls.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $library.showShort) {
                        ForEach(library.shortCalls) { call in
                            CallRow(call: call, snippet: nil)
                        }
                    } label: {
                        Text(tr("Короткі записи · \(library.shortCalls.count)", "Short recordings · \(library.shortCalls.count)"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $library.query, placement: .sidebar, prompt: tr("Пошук у розмовах", "Search conversations"))
    }
}

private struct CallRow: View {
    let call: CallRecord
    /// The matching words while searching, shown instead of the date.
    var snippet: String?

    var body: some View {
        HStack(spacing: 10) {
            AppBadge(app: call.meta.app, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(call.title).fontWeight(.medium).lineLimit(1)
                Text(snippet ?? Format.dayTime(call.meta.started))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Text(Format.minutes(call.meta.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Overview

/// Fades and lifts a block in when the page opens, one after another. Reduce Motion: no movement.
private struct Appear: ViewModifier {
    let shown: Bool
    let order: Int
    let reduce: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduce ? 1 : 0)
            .offset(y: shown || reduce ? 0 : 14)
            .animation(reduce ? nil : .spring(response: 0.55, dampingFraction: 0.86).delay(Double(order) * 0.07), value: shown)
    }
}

@MainActor
private final class RevealModel: ObservableObject {
    @Published var shown = false
}

private struct OverviewView: View {
    @ObservedObject var library: CallLibrary
    @StateObject private var reveal = RevealModel()
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func appear(_ order: Int) -> Appear {
        Appear(shown: reveal.shown, order: order, reduce: reduce)
    }

    /// 0 until the page has opened, then 1: bars grow from the baseline.
    private var grow: Double { reveal.shown || reduce ? 1 : 0 }

    /// Changes when the bars should move: the page opened, or another period was picked.
    private var motionKey: String { "\(reveal.shown)-\(library.period.rawValue)" }
    private var motion: Animation? { reduce ? nil : .smooth(duration: 0.6) }

    var body: some View {
        let overview = library.overview
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Огляд", "Overview")).font(.largeTitle.bold())
                        if let note = library.historyNote {
                            Text(note).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Picker("", selection: $library.period) {
                        ForEach(Period.allCases) { period in
                            Text(period.title).tag(period)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 440)
                }
                .modifier(appear(0))

                if !library.loaded {
                    ProgressView(tr("Відкриваю дзвінки…", "Loading calls…"))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else if overview.calls == 0 {
                    ContentUnavailableView(tr("За цей період дзвінків немає", "No calls in this period"), systemImage: "phone",
                                           description: Text(tr("Обери довший період або запиши дзвінок.", "Pick a longer period or record a call.")))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    hero(overview).modifier(appear(1))
                    stats(overview).modifier(appear(2))
                    people(overview).modifier(appear(3))
                    HStack(alignment: .top, spacing: 16) {
                        Card(tr("Програми", "Apps"), subtitle: tr("години", "hours")) { apps(overview) }
                        Card(tr("Дні тижня", "Weekdays"), subtitle: tr("кількість дзвінків", "number of calls")) { weekdays(overview) }
                    }
                    .modifier(appear(4))
                    if overview.trend.count > 1 {
                        HStack(alignment: .top, spacing: 16) {
                            Card(tr("Твій темп", "Your pace"), subtitle: tr("слів за хвилину, по дзвінках", "words per minute, by call")) { pace(overview) }
                            Card(tr("Твоя частка розмови", "Your talk share"), subtitle: tr("%, по дзвінках", "%, by call")) { share(overview) }
                        }
                        .modifier(appear(5))
                    }
                }
            }
            .padding(28)
        }
        .onAppear { reveal.shown = true }
    }

    // MARK: Blocks

    /// One big number, and the activity that makes it.
    private func hero(_ overview: Overview) -> some View {
        let hours = String(format: "%.1f", overview.hours).replacingOccurrences(of: ".", with: tr(",", "."))
        let average = Int(overview.averageMinutes.rounded())
        let note = "\(Format.calls(overview.calls)) · " + tr("в середньому \(average) хв", "\(average) min on average")
        return HStack(alignment: .center, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("У розмовах", "In conversations")).font(.callout).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(hours)
                        .font(.system(size: 60, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(tr("год", "h")).font(.title3).foregroundStyle(.secondary)
                }
                .animation(reduce ? nil : .snappy, value: hours)
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(reduce ? nil : .snappy, value: note)
            }
            .frame(width: 230, alignment: .leading)
            activity(overview)
        }
        .padding(22)
        .modifier(Surface(radius: 18))
    }

    private func activity(_ overview: Overview) -> some View {
        Chart(overview.buckets) { bucket in
            BarMark(x: .value(tr("Період", "Period"), bucket.id, unit: overview.bucketUnit),
                    y: .value(tr("Години", "Hours"), bucket.hours * grow))
                .foregroundStyle(Theme.accent.gradient)
                .cornerRadius(4)
        }
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks { _ in AxisValueLabel() } }
        .frame(height: 150)
        .animation(motion, value: motionKey)
    }

    /// The rest of the numbers: plain text on the page, no boxes.
    private func stats(_ overview: Overview) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .topLeading), count: 4),
                  alignment: .leading, spacing: 18) {
            Stat(title: tr("Твоя частка розмови", "Your talk share"),
                 value: overview.myShare.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                 note: tr("від усього сказаного", "of everything said"), animated: !reduce)
            Stat(title: tr("Твій темп", "Your pace"),
                 value: overview.myPace.map { tr("\($0) сл/хв", "\($0) wpm") } ?? "—",
                 note: tr("комфортно", "comfortable") + " \(Int(CallStats.paceRange.lowerBound))–\(Int(CallStats.paceRange.upperBound))", animated: !reduce)
            Stat(title: tr("Твоїх запитань", "Your questions"), value: "\(overview.questionsAsked)", note: "", animated: !reduce)
            Stat(title: tr("Ти перебив", "You interrupted"), value: "\(overview.interruptions)",
                 note: tr("разів", overview.interruptions == 1 ? "time" : "times"), animated: !reduce)
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func people(_ overview: Overview) -> some View {
        Card(tr("Люди", "People"), subtitle: tr("з ким найчастіше говориш", "who you talk to most")) {
            if overview.people.isEmpty {
                Text(tr("Тут з'являться люди, щойно ти впишеш їхні імена в дзвінку на вкладці «Учасники».",
                        "People show up here once you name them on a call's “Participants” tab."))
                    .foregroundStyle(.secondary)
            } else {
                let top = max(overview.people.map(\.minutes).max() ?? 1, 1)
                VStack(spacing: 10) {
                    ForEach(overview.people.prefix(8)) { person in
                        HStack(spacing: 12) {
                            Avatar(name: person.id, color: Theme.color(for: person.id), size: 28)
                            Text(person.id).frame(width: 110, alignment: .leading).lineLimit(1)
                            GeometryReader { box in
                                Capsule()
                                    .fill(Theme.color(for: person.id).gradient.opacity(0.85))
                                    .frame(width: max(6, box.size.width * CGFloat(person.minutes / top) * grow))
                                    .frame(maxHeight: .infinity, alignment: .center)
                                    .animation(motion, value: motionKey)
                            }
                            .frame(height: 10)
                            Text(tr("\(person.calls) дзв.", plural(person.calls, "call")) + " · \(Format.minutes(person.minutes * 60))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 150, alignment: .trailing)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { library.selection = CallLibrary.peopleID }
                        .help(tr("Відкрити «Люди»", "Open “People”"))
                    }
                }
            }
        }
    }

    private func apps(_ overview: Overview) -> some View {
        Chart(overview.apps) { app in
            BarMark(x: .value(tr("Години", "Hours"), app.hours * grow), y: .value(tr("Програма", "App"), Labels.app(app.id)))
                .foregroundStyle(AppStyle.color(app.id).gradient)
                .cornerRadius(4)
                .annotation(position: .trailing) {
                    Text("\(app.calls)").font(.caption2).foregroundStyle(.secondary)
                }
        }
        .chartXAxis(.hidden)
        .frame(height: max(80, CGFloat(overview.apps.count) * 34))
        .animation(motion, value: motionKey)
    }

    private func weekdays(_ overview: Overview) -> some View {
        Chart(overview.weekdays) { day in
            BarMark(x: .value(tr("День", "Day"), day.label), y: .value(tr("Дзвінків", "Calls"), Double(day.calls) * grow))
                .foregroundStyle(Theme.accent.opacity(0.75).gradient)
                .cornerRadius(4)
        }
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks { _ in AxisValueLabel() } }
        .frame(height: 160)
        .animation(motion, value: motionKey)
    }

    private func pace(_ overview: Overview) -> some View {
        Chart {
            ForEach(overview.trend.filter { $0.pace != nil }) { point in
                LineMark(x: .value(tr("Дата", "Date"), point.id), y: .value(tr("Слів/хв", "Words/min"), point.pace ?? 0))
                    .interpolationMethod(.monotone)
                PointMark(x: .value(tr("Дата", "Date"), point.id), y: .value(tr("Слів/хв", "Words/min"), point.pace ?? 0))
            }
            RuleMark(y: .value(tr("Нижня межа", "Lower limit"), CallStats.paceRange.lowerBound))
                .foregroundStyle(.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            RuleMark(y: .value(tr("Верхня межа", "Upper limit"), CallStats.paceRange.upperBound))
                .foregroundStyle(.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .foregroundStyle(Theme.accent)
        .frame(height: 180)
    }

    private func share(_ overview: Overview) -> some View {
        Chart {
            ForEach(overview.trend.filter { $0.share != nil }) { point in
                LineMark(x: .value(tr("Дата", "Date"), point.id), y: .value("%", (point.share ?? 0) * 100))
                    .interpolationMethod(.monotone)
                PointMark(x: .value(tr("Дата", "Date"), point.id), y: .value("%", (point.share ?? 0) * 100))
            }
            RuleMark(y: .value(tr("Порівну", "Even"), 50))
                .foregroundStyle(.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .foregroundStyle(Theme.accent)
        .chartYScale(domain: 0.0...100.0)
        .frame(height: 180)
    }
}

/// A number with a caption, no box.
private struct Stat: View {
    let title: String
    let value: String
    let note: String
    let animated: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(animated ? .snappy : nil, value: value)
            Text(note.isEmpty ? " " : note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

// MARK: - Call

private struct CallDetail: View {
    let call: CallRecord
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel

    private var media: (url: URL, isVideo: Bool)? {
        let fm = FileManager.default
        if fm.fileExists(atPath: call.layout.video.path) { return (call.layout.video, true) }
        if fm.fileExists(atPath: call.layout.audio.path) { return (call.layout.audio, false) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !call.pieces.isEmpty {
                TalkStrip(call: call, player: player, canSeek: media != nil)
            }
            if let marks = call.meta.bookmarks, !marks.isEmpty {
                BookmarkList(call: call, player: player, canSeek: media != nil)
            }
            if let media {
                PlayerView(player: player.player)
                    .frame(height: media.isVideo ? 300 : 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            } else {
                Label(call.meta.mediaDeleted == true
                        ? tr("Запис видалено. Розшифровка, статистика й учасники збережені.",
                             "Recording deleted. Transcript, statistics and participants are kept.")
                        : tr("Запису немає на місці (переміщено або видалено). Розшифровка, статистика й учасники збережені.",
                             "Recording is missing (moved or deleted). Transcript, statistics and participants are kept."),
                      systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Picker("", selection: $player.tab) {
                Text(tr("Розшифровка", "Transcript")).tag(CabinetTab.transcript)
                Text(tr("Аналіз", "Report")).tag(CabinetTab.analysis)
                Text(tr("Статистика", "Statistics")).tag(CabinetTab.stats)
                Text(tr("Учасники", "Participants")).tag(CabinetTab.people)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)

            Group {
                switch player.tab {
                case .transcript: TranscriptView(call: call, player: player, query: library.query)
                case .analysis: AnalysisView(call: call)
                case .stats: StatsView(call: call)
                case .people: PeopleView(call: call, library: library, player: player)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: call.id) {
            player.load(media?.url)
        }
        .confirmationDialog(tr("Видалити запис цього дзвінка?", "Delete this call's recording?"), isPresented: $library.askDeleteMedia) {
            Button(tr("Видалити запис", "Delete Recording"), role: .destructive) {
                player.load(nil)
                library.deleteMedia(of: call.id)
            }
            Button(tr("Скасувати", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Відео й аудіо потраплять у Смітник. Розшифровка, статистика й учасники залишаться.", "Video and audio go to the Trash. The transcript, statistics and participants stay."))
        }
        .confirmationDialog(tr("Видалити дзвінок повністю?", "Delete the whole call?"), isPresented: $library.askDeleteCall) {
            Button(tr("Видалити все", "Delete Everything"), role: .destructive) {
                player.load(nil)
                library.deleteCall(call.id)
            }
            Button(tr("Скасувати", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("У Смітник потраплять і запис, і розшифровка зі статистикою: дзвінок зникне з «Огляду».", "The recording, transcript and statistics go to the Trash; the call disappears from “Overview”."))
        }
        .sheet(isPresented: $library.remindersOpen) {
            RemindersSheet(library: library, call: call)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            AppBadge(app: call.meta.app, size: 44)
            VStack(alignment: .leading, spacing: 8) {
                Text(call.title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                FlowRow(spacing: 6) {
                    Chip(icon: "calendar", text: Format.day(call.meta.started))
                    Chip(icon: "clock", text: Format.timeRange(call.meta.started, call.meta.duration))
                    Chip(icon: "timer", text: Format.minutes(call.meta.duration))
                    if call.speakers.count > 1 {
                        Button { player.tab = .people } label: {
                            HStack(spacing: -7) {
                                ForEach(call.speakers.prefix(5), id: \.self) { speaker in
                                    Avatar(name: call.name(of: speaker),
                                           color: Palette.color(for: speaker, in: call.speakers), size: 22)
                                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                                }
                            }
                            .padding(.leading, 4)
                        }
                        .buttonStyle(.plain)
                        .help(call.speakers.map { call.name(of: $0) }.joined(separator: ", "))
                        .accessibilityLabel(tr("Учасники", "Participants"))
                    }
                    if let calendar = call.meta.event?.calendar {
                        Chip(icon: "calendar.badge.checkmark", text: calendar)
                            .help(tr("Назва дзвінка — з події в Календарі macOS", "Call name taken from a macOS Calendar event"))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                if media != nil {
                    Button(tr("Відео й аудіо у Finder", "Video and Audio in Finder")) { NSWorkspace.shared.open(call.layout.mediaFolder) }
                }
                Button(tr("Відкрити .txt", "Open .txt")) { NSWorkspace.shared.open(call.layout.transcript) }
                if !call.pieces.isEmpty {
                    Button(tr("Скопіювати розшифровку", "Copy Transcript")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(call.clipboardText, forType: .string)
                    }
                    Menu(tr("Експортувати…", "Export…")) {
                        Button("Markdown") { CallExport.presentSavePanel(for: call, format: .markdown) }
                        Button("SRT") { CallExport.presentSavePanel(for: call, format: .srt) }
                        Button("VTT") { CallExport.presentSavePanel(for: call, format: .vtt) }
                        Button("TXT") { CallExport.presentSavePanel(for: call, format: .txt) }
                    }
                }
                if !call.pieces.isEmpty, AIProvider.current.isReady {
                    Button(Analyst.load(call.layout) == nil ? tr("Зробити звіт про дзвінок", "Create Call Report") : tr("Зробити звіт заново", "Redo Report")) {
                        player.tab = .analysis
                        Task { await Analyst.shared.run(call.layout) }
                    }
                }
                if Analyst.load(call.layout) != nil || !call.pieces.isEmpty {
                    Button(tr("Додати задачі в Нагадування…", "Add tasks to Reminders…")) {
                        library.prepareReminders(for: call)
                    }
                }
                if call.layout.hasTracks {
                    Divider()
                    Button(tr("Розшифрувати заново", "Transcribe Again")) { library.onReprocess(call.layout) }
                }
                Divider()
                if media != nil || call.layout.hasTracks {
                    Button(tr("Видалити запис (відео й аудіо)…", "Delete Recording (Video and Audio)…")) { library.askDeleteMedia = true }
                }
                Button(tr("Видалити дзвінок повністю…", "Delete Whole Call…"), role: .destructive) { library.askDeleteCall = true }
            } label: {
                Label(tr("Дії", "Actions"), systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}

/// Who spoke when, across the whole call. A click jumps the recording there (when it exists).
private struct TalkStrip: View {
    let call: CallRecord
    @ObservedObject var player: PlayerModel
    let canSeek: Bool

    var body: some View {
        let total = max(call.meta.duration, call.turns.last?.end ?? 1, 1)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06))
                    ForEach(Array(call.turns.enumerated()), id: \.offset) { _, turn in
                        Rectangle()
                            .fill(Palette.color(for: turn.speaker, in: call.speakers))
                            .frame(width: max(1.5, box.size.width * (turn.end - turn.start) / total))
                            .offset(x: box.size.width * turn.start / total)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
                .onTapGesture { point in
                    guard canSeek else { return }
                    player.play(from: total * Double(point.x / max(box.size.width, 1)))
                }
            }
            .frame(height: 12)
            HStack(spacing: 14) {
                ForEach(call.speakers, id: \.self) { speaker in
                    HStack(spacing: 5) {
                        Circle().fill(Palette.color(for: speaker, in: call.speakers)).frame(width: 7, height: 7)
                        Text(call.name(of: speaker)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct Turn: Identifiable {
    let id: Int
    let segment: Segment
}

private struct BookmarkList: View {
    let call: CallRecord
    @ObservedObject var player: PlayerModel
    let canSeek: Bool

    private var clusters: [Bookmarks.Cluster] {
        Bookmarks.clusters(marks: call.meta.bookmarks ?? [], turns: call.turns) { call.name(of: $0) }
    }

    var body: some View {
        let rows = clusters
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bookmark.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(tr("Важливі моменти", "Important moments"))
                    .font(.subheadline.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
            // A scroll view takes all the height offered, so use one only for a long list.
            let list = VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, cluster in
                    clusterRow(cluster)
                }
            }
            if rows.count > 3 {
                ScrollView { list }.frame(height: 116)
            } else {
                list
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Surface(radius: 12))
    }

    private func span(_ cluster: Bookmarks.Cluster) -> String {
        let start = Timecode.short(cluster.start)
        guard cluster.marks.count > 1, cluster.end - cluster.start >= 1 else { return start }
        return "\(start)–\(Timecode.short(cluster.end))"
    }

    private func clusterRow(_ cluster: Bookmarks.Cluster) -> some View {
        Button {
            guard canSeek else { return }
            player.play(from: cluster.start)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(span(cluster))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 96, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    if !cluster.speaker.isEmpty {
                        Text(cluster.speaker).font(.caption.weight(.semibold)).lineLimit(1)
                    }
                    if !cluster.preview.isEmpty {
                        Text(cluster.preview).font(.callout).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Слухати з \(span(cluster)), \(cluster.speaker): \(cluster.preview)",
                               "Play from \(span(cluster)), \(cluster.speaker): \(cluster.preview)"))
    }
}

/// Chips that wrap onto the next line instead of running off a narrow window.
private struct FlowRow: SwiftUI.Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: SwiftUI.Layout.Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var row: CGFloat = 0
        var used: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + spacing + size.width > limit {
                y += row + spacing
                x = 0
                row = 0
            }
            if x > 0 { x += spacing }
            x += size.width
            row = max(row, size.height)
            used = max(used, x)
        }
        let width = limit == .greatestFiniteMagnitude ? used : min(used, limit)
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: SwiftUI.Layout.Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var row: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + spacing + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            if x > bounds.minX { x += spacing }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: size.width, height: size.height))
            x += size.width
            row = max(row, size.height)
        }
    }
}

private struct TranscriptView: View {
    let call: CallRecord
    @ObservedObject var player: PlayerModel
    /// The sidebar search: matches are highlighted and the first one is scrolled to.
    let query: String

    var body: some View {
        if call.pieces.isEmpty {
            // Calls transcribed before segments were kept: show the plain text.
            ScrollView {
                Text((try? String(contentsOf: call.layout.transcript, encoding: .utf8)) ?? tr("Розшифровки ще немає.", "No transcript yet."))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            let turns = call.turns.enumerated().map { Turn(id: $0.offset, segment: $0.element) }
            let bookmarked = Bookmarks.highlights(turns: call.turns, bookmarks: call.meta.bookmarks ?? [])
            let needle = query.trimmingCharacters(in: .whitespaces)
            let firstMatch = needle.isEmpty ? nil : turns.first(where: {
                $0.segment.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            })
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(turns) { item in
                            let turn = item.segment
                            let name = call.name(of: turn.speaker)
                            let color = Palette.color(for: turn.speaker, in: call.speakers)
                            let marked = bookmarked.contains(item.id)
                            HStack(alignment: .top, spacing: 12) {
                                Avatar(name: name, color: color, size: 30)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(color)
                                        if marked {
                                            Image(systemName: "bookmark.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.orange)
                                                .accessibilityLabel(tr("Позначений момент", "Bookmarked moment"))
                                        }
                                        Spacer(minLength: 8)
                                        Button {
                                            player.play(from: turn.start)
                                        } label: {
                                            Text(Timecode.short(turn.start))
                                                .font(.caption.monospacedDigit())
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel(tr("Слухати з \(Timecode.string(turn.start))",
                                                               "Play from \(Timecode.string(turn.start))"))
                                    }
                                    Text(Self.highlight(turn.text, needle))
                                        .textSelection(.enabled)
                                        .lineSpacing(4)
                                        .frame(maxWidth: 680, alignment: .leading)
                                }
                            }
                            .padding(.vertical, 2)
                            .padding(.leading, marked ? 10 : 0)
                            .overlay(alignment: .leading) {
                                if marked {
                                    Capsule().fill(Color.orange).frame(width: 3).padding(.vertical, 6)
                                }
                            }
                            .id(item.id)
                        }
                    }
                    .padding(.vertical, 4)
                }
                // Opened from a source of an answer: straight to that replica.
                .task(id: player.reveal) {
                    guard let seconds = player.reveal,
                          let index = Bookmarks.turnIndex(at: seconds, in: call.turns) else { return }
                    // The page is still being laid out (the player loads above the list), and a lazy
                    // list ignores a scroll that comes too early: try again once it has settled.
                    for delay in [150, 500, 1100] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(index, anchor: .center)
                    }
                    player.reveal = nil
                }
                // Opened from a search: straight to the first match, player cued there.
                .task(id: "\(call.id)|\(needle)") {
                    guard let firstMatch else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation { proxy.scrollTo(firstMatch.id, anchor: .center) }
                    player.seek(to: firstMatch.segment.start)
                }
            }
        }
    }

    private static func highlight(_ text: String, _ needle: String) -> AttributedString {
        var result = AttributedString(text)
        guard !needle.isEmpty else { return result }
        var from = result.startIndex
        while from < result.endIndex,
              let range = result[from...].range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            result[range].backgroundColor = Color.yellow.opacity(0.35)
            from = range.upperBound
        }
        return result
    }
}

private struct StatsView: View {
    let call: CallRecord

    var body: some View {
        if let stats = call.stats {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Card(tr("Хто скільки говорив", "Who talked how much"), subtitle: nil) { shares(stats) }
                    tiles(stats)
                    if stats.pace.count > 1 {
                        Card(tr("Твій темп по хвилинах", "Your pace by minute"), subtitle: tr("слів за хвилину", "words per minute")) { pace(stats) }
                    }
                }
                .padding(.vertical, 4)
            }
        } else {
            Text(tr("Статистика є лише для дзвінків, розшифрованих новою версією. Меню «Дії» → «Розшифрувати заново», поки технічні файли ще не очищені.",
                    "Statistics exist only for calls transcribed by the new version. Use “Actions” → “Transcribe Again” while the technical files are still there."))
                .foregroundStyle(.secondary)
        }
    }

    private func shares(_ stats: CallStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(stats.shares) { share in
                        Rectangle()
                            .fill(Palette.color(for: share.id, in: call.speakers))
                            .frame(width: max(2, (geometry.size.width - CGFloat(stats.shares.count) * 2) * CGFloat(share.fraction)))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 14)
            ForEach(stats.shares) { share in
                HStack(spacing: 8) {
                    Circle().fill(Palette.color(for: share.id, in: call.speakers)).frame(width: 9, height: 9)
                    Text(call.name(of: share.id))
                    Spacer()
                    Text("\(Int((share.fraction * 100).rounded()))% · \(Format.minutes(share.seconds))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func tiles(_ stats: CallStats) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
            Tile(icon: "speedometer", tint: .orange, title: tr("Твій темп", "Your pace"),
                 value: stats.myPace.map { tr("\($0) сл/хв", "\($0) wpm") } ?? "—",
                 note: tr("комфортно", "comfortable") + " \(Int(CallStats.paceRange.lowerBound))–\(Int(CallStats.paceRange.upperBound))")
            Tile(icon: "questionmark.bubble.fill", tint: .green, title: tr("Запитання", "Questions"),
                 value: "\(stats.questionsMine) / \(stats.questionsTheirs)", note: tr("ти поставив / тобі", "you asked / asked you"))
            Tile(icon: "bolt.horizontal.fill", tint: .pink, title: tr("Перебивання", "Interruptions"),
                 value: "\(stats.interruptedByMe) / \(stats.interruptedMe)", note: tr("ти перебив / тебе", "by you / of you"))
            Tile(icon: "hourglass", tint: .indigo, title: tr("Пауза перед відповіддю", "Pause before reply"),
                 value: stats.responsePause.map { String(format: tr("%.1f с", "%.1f s"), $0) } ?? "—", note: tr("в середньому", "on average"))
            Tile(icon: "text.bubble.fill", tint: .blue, title: tr("Найдовший монолог", "Longest monologue"),
                 value: stats.longest.map { Format.minutes($0.seconds) } ?? "—",
                 note: stats.longest.map { "\(call.name(of: $0.speaker)), " + tr("з", "from") + " \(Timecode.string($0.start))" } ?? "")
            Tile(icon: "exclamationmark.bubble.fill", tint: .red, title: tr("Слова-паразити", "Filler words"),
                 value: "\(stats.fillers.reduce(0) { $0 + $1.count })",
                 note: stats.fillers.prefix(3).map { tr("«\($0.word)»", "“\($0.word)”") + " \($0.count)" }.joined(separator: ", "))
        }
    }

    private func pace(_ stats: CallStats) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(stats.pace) { point in
                    LineMark(x: .value(tr("Хвилина", "Minute"), point.minute), y: .value(tr("Слів за хвилину", "Words per minute"), point.wpm))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.orange)
                    PointMark(x: .value(tr("Хвилина", "Minute"), point.minute), y: .value(tr("Слів за хвилину", "Words per minute"), point.wpm))
                        .foregroundStyle(CallStats.paceRange.contains(point.wpm) ? Color.orange : Color.red)
                }
                RuleMark(y: .value(tr("Нижня межа", "Lower limit"), CallStats.paceRange.lowerBound))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                RuleMark(y: .value(tr("Верхня межа", "Upper limit"), CallStats.paceRange.upperBound))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            .chartXAxisLabel(tr("хвилина дзвінка", "minute of the call"))
            .frame(height: 200)
            let outside = stats.pace.filter { !CallStats.paceRange.contains($0.wpm) }
            if !outside.isEmpty {
                Text(tr("Поза комфортним темпом: ", "Outside the comfortable pace: ") + outside.prefix(12)
                    .map { tr("\($0.minute) хв — \(Int($0.wpm))", "min \($0.minute): \(Int($0.wpm))") }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PeopleView: View {
    let call: CallRecord
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel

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
        Form {
            Section {
                ForEach(call.speakers, id: \.self) { speaker in
                    HStack(spacing: 10) {
                        Avatar(name: call.name(of: speaker), color: Palette.color(for: speaker, in: call.speakers), size: 26)
                        TextField(Labels.speaker(speaker), text: Binding(
                            get: { call.meta.speakerNames?[speaker] ?? "" },
                            set: { library.rename(speaker, to: $0, in: call.id) }
                        ), prompt: Text(tr("Ім'я", "Name")))
                        if player.url != nil, let start = longest(of: speaker) {
                            Button { player.sample(from: start) } label: { Image(systemName: "play.circle") }
                                .buttonStyle(.borderless)
                                .help(tr("Послухати кілька секунд цього голосу", "Play a few seconds of this voice"))
                        }
                        if speaker != Transcriber.me, (call.meta.speakerNames?[speaker] ?? "").isEmpty {
                            let ideas = library.nameIdeas(for: call)
                            if !ideas.isEmpty {
                                Menu {
                                    ForEach(ideas, id: \.self) { name in
                                        Button(name) { library.rename(speaker, to: name, in: call.id) }
                                    }
                                } label: {
                                    Image(systemName: "person.crop.circle.badge.plus")
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .help(tr("Обрати з учасників зустрічі та вже знайомих людей", "Pick from meeting guests and people you know"))
                            }
                        }
                        if let twin = twin(of: speaker) {
                            Button(tr("Це одна людина — об'єднати", "Same person: merge")) { library.merge(speaker, into: twin, in: call.id) }
                                .help(tr("Усе сказане цим голосом перейде до «\(call.name(of: twin))» вище: одна людина, один рядок.", "Everything this voice said moves to “\(call.name(of: twin))” above: one person, one row."))
                        } else if (call.meta.recognized ?? []).contains(speaker) {
                            Text(tr("впізнано за голосом", "recognized by voice"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(tr("Так", "Yes")) { library.confirm(speaker, in: call.id) }
                                .help(tr("Підтвердити: цей запис голосу допоможе впізнавати людину надалі. Якщо не так — просто виправ ім'я.", "Confirm: this voice sample will help recognize them later. If wrong, just fix the name."))
                        } else if let guess = call.meta.suggested?[speaker],
                                  (call.meta.speakerNames?[speaker] ?? "").isEmpty {
                            Text(tr("не впевнений", "not sure"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(tr("Схоже на «\(guess)»?", "Sounds like “\(guess)”?")) { library.confirm(speaker, in: call.id) }
                                .help(tr("Голос схожий, але не настільки, щоб підписати самому. Натисни, якщо це справді ця людина.", "Similar, but not enough to name automatically. Click if it really is them."))
                        }
                    }
                }
            } footer: {
                Text(tr("Імена потрапляють у розшифровку цього дзвінка, у .txt і в «Огляд» → «Люди». Rozmova запам'ятовує голоси, які ти назвав або підтвердив, і підписує їх у наступних дзвінках лише тоді, коли певна. Якщо голос лише схожий — запропонує ім'я, а незнайомий лишить без імені.",
                        "Names go into this call's transcript, the .txt and “Overview” → “People”. Rozmova remembers voices you named or confirmed and names them in later calls only when sure. A similar voice gets a suggestion; an unknown one stays unnamed."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - People

/// Everyone Rozmova knows by voice: which recordings taught it, with a way to fix mistakes.
private struct PeoplePage: View {
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel

    private func askName(for person: Person) {
        let alert = NSAlert()
        alert.messageText = tr("Як називати «\(person.name)»?", "What should “\(person.name)” be called?")
        alert.informativeText = tr("Ім'я зміниться в усіх дзвінках. Якщо вписати ім'я людини, яка вже є в списку, вони стануть однією.",
                                  "The name changes in all calls. Enter the name of someone already listed to merge the two.")
        let field = NSTextField(string: person.name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: tr("Зберегти", "Save"))
        alert.addButton(withTitle: tr("Скасувати", "Cancel"))
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            library.renamePerson(person.name, to: field.stringValue)
        }
    }

    var body: some View {
        let others = library.people.filter { $0.name != Transcriber.me }
            .sorted { $0.samples.count == $1.samples.count ? $0.name < $1.name : $0.samples.count > $1.samples.count }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Люди", "People")).font(.largeTitle.bold())
                    Text(tr("Голоси, які ти назвав або підтвердив. За ними Rozmova підписує учасників у нових дзвінках.",
                            "Voices you named or confirmed. Rozmova uses them to name participants in new calls."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if others.isEmpty {
                    ContentUnavailableView(tr("Ще нікого", "Nobody yet"), systemImage: "person.2",
                                           description: Text(tr("Назви співрозмовника у вкладці «Учасники» будь-якого дзвінка.",
                                                          "Name a speaker on the “Participants” tab of any call.")))
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
                ForEach(others, id: \.name) { person in
                    Card(person.name, subtitle: tr("\(person.samples.count) зап. голосу", plural(person.samples.count, "voice sample"))) {
                        let samples = person.samples.sorted { $0.call > $1.call }
                        let open = library.openSamples.contains(person.name)
                        ForEach(open ? samples : Array(samples.prefix(3)), id: \.key) { sample in
                            sampleRow(sample)
                        }
                        if samples.count > 3 {
                            Button(open ? tr("Згорнути", "Show Less") : tr("Показати всі \(samples.count)", "Show All \(samples.count)")) {
                                if open { library.openSamples.remove(person.name) } else { library.openSamples.insert(person.name) }
                            }
                            .buttonStyle(.link)
                        }
                        let together = library.calls(with: person.name)
                        if !together.isEmpty {
                            Divider().padding(.vertical, 2)
                            Text(tr("Розмови · \(together.count)", "Conversations · \(together.count)")).font(.callout).foregroundStyle(.secondary)
                            ForEach(together.prefix(6)) { call in
                                Button {
                                    library.selection = call.id
                                } label: {
                                    HStack {
                                        Text(call.title).lineLimit(1)
                                        Spacer()
                                        Text(Format.dayTime(call.meta.started) + " · " + Format.minutes(call.meta.duration))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            if together.count > 6 {
                                Text(tr("і ще \(together.count - 6)", "and \(together.count - 6) more")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Button(tr("Перейменувати…", "Rename…")) { askName(for: person) }
                            if others.count > 1 {
                                Menu(tr("Це та сама людина, що й…", "Same Person As…")) {
                                    ForEach(others.filter { $0.name != person.name }, id: \.name) { other in
                                        Button(other.name) { library.renamePerson(person.name, to: other.name) }
                                    }
                                }
                                .fixedSize()
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                if let me = library.people.first(where: { $0.name == Transcriber.me }) {
                    Card(tr("Мій голос", "My voice"), subtitle: tr("\(me.samples.count) зап.", plural(me.samples.count, "sample"))) {
                        Text(tr("Зразки з дзвінків у навушниках. За ними Rozmova відрізняє тебе від людей, які сидять поруч і говорять у той самий мікрофон.",
                                "Samples from calls on headphones. Rozmova uses them to tell you apart from people nearby speaking into the same microphone."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(24)
        }
    }

    private func sampleRow(_ sample: VoiceSample) -> some View {
        let call = library.calls.first { $0.id == sample.call }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(call?.title ?? tr("Дзвінок видалено", "Call deleted"))
                Text((call.map { Format.dayTime($0.meta.started) + " · " } ?? "") + tr("говорив(ла) ", "spoke ") + Format.minutes(sample.seconds))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if call != nil {
                Button(tr("Відкрити", "Open")) {
                    player.tab = .people
                    library.selection = sample.call
                }
                .help(tr("Відкрити дзвінок на вкладці «Учасники»: там голос можна послухати", "Open the call's “Participants” tab to hear the voice"))
            }
            Button { library.removeSample(sample) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(tr("Не вчитися на цьому записі: якщо тут підписано не ту людину", "Don't learn from this sample (wrong person named)"))
        }
    }
}

// MARK: - Building blocks

struct Card<Content: View>: View {
    let title: String
    let subtitle: String?
    let content: Content

    init(_ title: String, subtitle: String?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.headline)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Surface(radius: 16))
    }
}

private struct Tile: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(tint.gradient))
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .modifier(Surface(radius: 14))
    }
}

struct Chip: View {
    let icon: String
    let text: String

    var body: some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

struct Avatar: View {
    let name: String
    let color: Color
    let size: CGFloat

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(color.gradient))
    }
}

/// A colored rounded square with a symbol for the call app.
struct AppBadge: View {
    let app: String
    let size: CGFloat

    var body: some View {
        Image(systemName: AppStyle.symbol(app))
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27).fill(AppStyle.color(app).gradient))
    }
}

enum AppStyle {
    static func symbol(_ app: String) -> String {
        switch app {
        case "Zoom", "FaceTime", "Webex": return "video.fill"
        case "Chrome", "Safari", "Arc", "Firefox", "Edge", "Brave", "Opera": return "globe"
        case "Telegram": return "paperplane.fill"
        case "Slack": return "number"
        case "Teams": return "person.3.fill"
        case "Discord": return "gamecontroller.fill"
        case "WhatsApp", "Viber", "Skype": return "phone.fill"
        default: return "waveform"
        }
    }

    static func color(_ app: String) -> Color {
        switch app {
        case "Zoom", "Webex": return .blue
        case "FaceTime", "WhatsApp": return .green
        case "Chrome", "Safari", "Arc", "Firefox", "Edge", "Brave", "Opera": return .teal
        case "Telegram", "Skype": return .cyan
        case "Slack": return .purple
        case "Teams", "Viber": return .indigo
        case "Discord": return .indigo
        default: return .gray
        }
    }
}

// MARK: - Helpers

/// The system AVPlayerView with its usual controls. SwiftUI's VideoPlayer wraps the same class
/// but crashes in an app built with `swift build`.
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
    }
}

/// One accent (the teal of the icon) and a calm surface: blocks are told apart by tone and
/// air, not by outlines.
enum Theme {
    static let accent = Color(red: 0.13, green: 0.66, blue: 0.53)
    private static let people: [Color] = [
        Color(red: 0.13, green: 0.66, blue: 0.53), .orange, .indigo, .pink, .cyan, .yellow, .purple, .mint,
    ]

    /// The same person always gets the same colour.
    static func color(for name: String) -> Color {
        // FNV-1a: close names (Артем, Таня) still land on different colours.
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in name.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return people[Int(hash % UInt64(people.count))]
    }
}

/// A block tone one step off the window background; no border.
struct Surface: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.primary.opacity(0.045)))
    }
}

enum Palette {
    private static let others: [Color] = [.orange, .green, .purple, .pink, .teal, .brown]

    static func color(for speaker: String, in speakers: [String]) -> Color {
        if speaker == Transcriber.me { return .blue }
        let index = speakers.filter { $0 != Transcriber.me }.firstIndex(of: speaker) ?? 0
        return others[index % others.count]
    }
}

enum Format {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateFormat = format
        return formatter
    }

    static func dayTime(_ date: Date) -> String {
        formatter(tr("EEE, d MMM, HH:mm", "EEE, MMM d, HH:mm")).string(from: date)
    }

    static func day(_ date: Date) -> String {
        formatter(tr("EEEE, d MMMM yyyy", "EEEE, MMMM d, yyyy")).string(from: date)
    }

    static func timeRange(_ start: Date, _ duration: Double) -> String {
        let time = formatter("HH:mm")
        return "\(time.string(from: start)) – \(time.string(from: start.addingTimeInterval(duration)))"
    }

    static func shortDay(_ date: Date) -> String {
        formatter(tr("d MMM yyyy", "MMM d, yyyy")).string(from: date)
    }

    /// 1 дзвінок, 2 дзвінки, 5 дзвінків, 21 дзвінок.
    static func calls(_ count: Int) -> String {
        if L10n.isEnglish { return plural(count, "call") }
        let word: String
        switch (count % 10, count % 100) {
        case (_, 11...14): word = "дзвінків"
        case (1, _): word = "дзвінок"
        case (2...4, _): word = "дзвінки"
        default: word = "дзвінків"
        }
        return "\(count) \(word)"
    }

    static func minutes(_ seconds: Double) -> String {
        if seconds < 60 { return tr("\(Int(seconds)) с", "\(Int(seconds)) s") }
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? tr("\(minutes) хв", "\(minutes) min")
            : tr("\(minutes / 60) год \(minutes % 60) хв", "\(minutes / 60) h \(minutes % 60) min")
    }
}

// MARK: - Analysis

/// The model's report on the call: every question discussed, decisions, who does what.
private struct AnalysisView: View {
    let call: CallRecord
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
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let report {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if let error = analyst.errors[call.id] {
                            Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        }
                        Spacer()
                        Button(tr("Скопіювати", "Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(report, forType: .string)
                        }
                        Button(tr("Відкрити .md", "Open .md")) { NSWorkspace.shared.open(Analyst.file(layout)) }
                        if AIProvider.current.isReady {
                            Button(tr("Зробити заново", "Redo")) { Task { await analyst.run(layout) } }
                        }
                    }
                    .controlSize(.small)
                    ScrollView {
                        MarkdownBlocks(text: report)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.trailing, 12)
                            .textSelection(.enabled)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text.magnifyingglass").font(.system(size: 30)).foregroundStyle(.secondary)
                    if call.pieces.isEmpty {
                        Text(tr("Немає розшифровки, тож аналізувати нічого.", "No transcript, so there is nothing to analyze.")).foregroundStyle(.secondary)
                    } else if !AIProvider.current.isReady {
                        Text(AIProvider.current.setupHint)
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if AIProvider.current == .apple, let url = AppleOnDevice.availability.settingsURL {
                            Button(tr("Відкрити System Settings", "Open System Settings")) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } else {
                        Text(tr("Докладний звіт про дзвінок: усі обговорені питання, домовленості, хто що робить.",
                                "A detailed call report: every topic discussed, agreements, who does what."))
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if let warn = AppleOnDevice.ukrainianWarning(forTranscriptLanguage: call.meta.language),
                           AIProvider.current == .apple {
                            Text(warn).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                        }
                        Button(tr("Зробити звіт", "Create Report")) { Task { await analyst.run(layout) } }
                            .buttonStyle(.borderedProminent)
                    }
                    if let error = analyst.errors[call.id] {
                        Text(error).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Just enough Markdown for the report: headings, bullets, paragraphs, inline bold/italic.
private struct MarkdownBlocks: View {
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
            inline(String(trimmed.dropFirst(4))).font(.headline).padding(.top, 4)
        } else if trimmed.hasPrefix("## ") {
            inline(String(trimmed.dropFirst(3))).font(.title3.weight(.semibold)).padding(.top, 8)
        } else if trimmed.hasPrefix("# ") {
            inline(String(trimmed.dropFirst(2))).font(.title2.weight(.bold)).padding(.top, 12)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                inline(String(trimmed.dropFirst(2)))
            }
            .padding(.leading, indent)
        } else if let item = Self.numberedItem(trimmed) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.0)
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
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

// MARK: - Reminders sheet

private struct RemindersSheet: View {
    @ObservedObject var library: CallLibrary
    let call: CallRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Додати задачі в Нагадування", "Add tasks to Reminders"))
                .font(.title3.weight(.semibold))
            Text(tr("Список «Rozmova» створиться при натисканні «Додати», якщо його ще немає.",
                    "The “Rozmova” list is created when you press Add, if it doesn’t exist yet."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if library.reminderBusy {
                ProgressView()
            } else {
                List {
                    ForEach($library.reminderTasks) { $task in
                        HStack(alignment: .top, spacing: 10) {
                            Toggle(tr("Додати цю задачу", "Include this task"), isOn: $task.included)
                                .labelsHidden()
                                .accessibilityLabel(tr("Додати: \($task.wrappedValue.what)",
                                                       "Include: \($task.wrappedValue.what)"))
                            VStack(alignment: .leading, spacing: 6) {
                                TextField(tr("Що зробити", "What to do"), text: $task.what)
                                    .font(.body)
                                HStack(alignment: .center, spacing: 8) {
                                    TextField(tr("Хто", "Who"), text: $task.who)
                                        .font(.callout)
                                        .frame(maxWidth: 200)
                                    Spacer(minLength: 4)
                                    Toggle(tr("Дедлайн", "Due date"), isOn: Binding(
                                        get: { $task.wrappedValue.due != nil },
                                        set: { on in
                                            if on {
                                                $task.wrappedValue.due = $task.wrappedValue.due ?? Date()
                                            } else {
                                                $task.wrappedValue.due = nil
                                            }
                                        }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .controlSize(.small)
                                    if $task.wrappedValue.due != nil {
                                        DatePicker(tr("Дата", "Date"), selection: Binding(
                                            get: { $task.wrappedValue.due ?? Date() },
                                            set: { $task.wrappedValue.due = $0 }
                                        ), displayedComponents: .date)
                                        .labelsHidden()
                                        .accessibilityLabel(tr("Дата", "Date"))
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .frame(minHeight: 240)
                Button { library.addBlankReminderTask() } label: {
                    Label(tr("Додати рядок", "Add row"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
            if !library.reminderNote.isEmpty {
                Text(library.reminderNote)
                    .font(.callout)
                    .foregroundStyle(library.reminderNoteWarns ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(tr("Скасувати", "Cancel")) { library.remindersOpen = false }
                Spacer()
                Button(tr("Додати", "Add")) { library.saveReminders(for: call) }
                    .buttonStyle(.borderedProminent)
                    .disabled(library.reminderBusy
                              || library.reminderTasks.filter { $0.included && !$0.what.trimmingCharacters(in: .whitespaces).isEmpty }.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 460)
    }
}

extension DesignShots {
    @ViewBuilder
    static func cabinetWindow(library: CallLibrary, player: PlayerModel) -> some View {
        CabinetView(library: library, player: player)
    }

    @ViewBuilder
    static func remindersSheet(library: CallLibrary, call: CallRecord) -> some View {
        RemindersSheet(library: library, call: call)
    }
}
