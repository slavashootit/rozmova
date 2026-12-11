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
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(DS.background)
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

/// Where playback is. Kept apart from `PlayerModel` so that only the player bar redraws
/// while the recording runs.
@MainActor
final class PlayerClock: ObservableObject {
    @Published var time = 0.0
    @Published var playing = false
    @Published var rate: Float = 1
}

/// One AVPlayer for the selected call; clicking a line seeks it.
@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    let clock = PlayerClock()
    private var timeObserver: Any?
    private var rateObserver: NSKeyValueObservation?

    init() {
        let clock = self.clock
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { time in
            MainActor.assumeIsolated { clock.time = time.seconds.isFinite ? time.seconds : 0 }
        }
        rateObserver = player.observe(\.timeControlStatus) { player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in clock.playing = playing }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    func toggle() {
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    func setRate(_ rate: Float) {
        clock.rate = rate
        player.defaultRate = rate
        if player.timeControlStatus != .paused { player.rate = rate }
    }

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
            clock.time = 0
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
        clock.time = seconds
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
        HStack(spacing: 0) {
            Sidebar(library: library)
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
            .background(DS.background)
        }
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 960, minHeight: 600)
        .dsWindow()
        .environment(\.locale, L10n.locale)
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

/// Chips that wrap onto the next line instead of running off a narrow window.
struct FlowRow: SwiftUI.Layout {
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
            .font(DS.font(size * 0.43, .bold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(Circle().fill(color.opacity(0.16)))
    }
}

/// A tinted rounded square with a symbol for the call app.
struct AppBadge: View {
    let app: String
    let size: CGFloat

    var body: some View {
        let color = DS.appColor(app)
        Image(systemName: AppStyle.symbol(app))
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28).fill(color.opacity(0.14)))
            .accessibilityHidden(true)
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

    static func color(_ app: String) -> Color { DS.appColor(app) }
}

// MARK: - Helpers

/// The system AVPlayerView with its usual controls. SwiftUI's VideoPlayer wraps the same class
/// but crashes in an app built with `swift build`.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
    }
}

enum Theme {
    static let accent = DS.accent
    static func color(for name: String) -> Color { DS.color(forPerson: name) }
}

/// A block tone one step off the window background; no border.
struct Surface: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.card(radius: radius)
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

// MARK: - Reminders sheet

struct RemindersSheet: View {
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
