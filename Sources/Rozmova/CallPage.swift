import AppKit
import SwiftUI

// MARK: - Page

struct CallDetail: View {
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
        GeometryReader { box in
            let narrow = box.size.width < 760
            VStack(alignment: .leading, spacing: narrow ? 10 : 14) {
                header
                if let media, media.isVideo {
                    PlayerView(player: player.player)
                        .frame(height: min(300, box.size.height * 0.3))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                PlayerBar(call: call, player: player, clock: player.clock, canPlay: media != nil)
                if media == nil { missingMedia }
                tabs
                Group {
                    switch player.tab {
                    case .transcript:
                        TranscriptTab(call: call, player: player, query: library.query, narrow: narrow)
                            .id(call.id)
                    case .analysis: AnalysisTab(call: call, library: library)
                    case .stats: StatsTab(call: call)
                    case .people: ParticipantsTab(call: call, library: library, player: player)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, narrow ? 24 : 32)
            .padding(.top, narrow ? 20 : 28)
            .padding(.bottom, 16)
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
        }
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

    private var missingMedia: some View {
        Label(call.meta.mediaDeleted == true
                ? tr("Запис видалено. Розшифровка, статистика й учасники збережені.",
                     "Recording deleted. Transcript, statistics and participants are kept.")
                : tr("Запису немає на місці (переміщено або видалено). Розшифровка, статистика й учасники збережені.",
                     "Recording is missing (moved or deleted). Transcript, statistics and participants are kept."),
              systemImage: "checkmark.circle")
            .font(DS.font(13))
            .foregroundStyle(DS.secondary)
    }

    // MARK: Header

    private var header: some View {
        // Side by side when there is room, the buttons below the title otherwise.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                heading.frame(minWidth: 380, maxWidth: .infinity, alignment: .leading)
                actions
            }
            VStack(alignment: .leading, spacing: 10) {
                heading
                actions
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(call.title)
                .font(DS.title(22))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            FlowRow(spacing: 10) {
                Text(Format.day(call.meta.started))
                    .font(DS.font(13))
                    .foregroundStyle(DS.secondary)
                    .frame(minHeight: 24)
                Text("\(Format.timeRange(call.meta.started, call.meta.duration))  ·  \(Format.minutes(call.meta.duration))")
                    .font(DS.mono(13))
                    .foregroundStyle(DS.secondary)
                    .frame(minHeight: 24)
                if call.speakers.count > 1 {
                    Button { player.tab = .people } label: {
                        HStack(spacing: 4) {
                            ForEach(call.speakers.prefix(5), id: \.self) { speaker in
                                Avatar(name: call.name(of: speaker), color: call.color(of: speaker), size: 24)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(call.speakers.map { call.name(of: $0) }.joined(separator: ", "))
                    .accessibilityLabel(tr("Учасники", "Participants"))
                }
                if let calendar = call.meta.event?.calendar {
                    Text(calendar)
                        .font(DS.font(12))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 24)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.borderStrong))
                        .help(tr("Назва дзвінка — з події в Календарі macOS", "Call name taken from a macOS Calendar event"))
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if !call.pieces.isEmpty {
                Menu {
                    Button("Markdown") { CallExport.presentSavePanel(for: call, format: .markdown) }
                    Button("SRT") { CallExport.presentSavePanel(for: call, format: .srt) }
                    Button("VTT") { CallExport.presentSavePanel(for: call, format: .vtt) }
                    Button("TXT") { CallExport.presentSavePanel(for: call, format: .txt) }
                } label: {
                    MenuFace { Text(tr("Експортувати…", "Export…")) }
                }
                .dsMenu()
                Button(tr("Задачі в Нагадування", "Tasks to Reminders")) { library.prepareReminders(for: call) }
                    .buttonStyle(.ds)
            }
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
                }
                if !call.pieces.isEmpty, AIProvider.current.isReady {
                    Button(Analyst.load(call.layout) == nil ? tr("Зробити звіт про дзвінок", "Create Call Report") : tr("Зробити звіт заново", "Redo Report")) {
                        player.tab = .analysis
                        Task { await Analyst.shared.run(call.layout) }
                    }
                }
                if call.pieces.isEmpty, Analyst.load(call.layout) != nil {
                    Button(tr("Додати задачі в Нагадування…", "Add tasks to Reminders…")) { library.prepareReminders(for: call) }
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
                MenuFace { Image(systemName: "ellipsis") }
            }
            .dsMenu()
            .accessibilityLabel(tr("Інші дії", "More actions"))
        }
        .fixedSize()
    }

    // MARK: Tabs

    private var tabs: some View {
        HStack(spacing: 4) {
            tab(.transcript, tr("Розшифровка", "Transcript"))
            tab(.analysis, tr("Аналіз", "Report"))
            tab(.stats, tr("Статистика", "Statistics"))
            tab(.people, tr("Учасники", "Participants"))
            Spacer()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(DS.border).frame(height: 1) }
    }

    private func tab(_ value: CabinetTab, _ title: String) -> some View {
        let on = player.tab == value
        return Button { player.tab = value } label: {
            Text(title)
                .font(DS.font(14, on ? .semibold : .regular))
                .foregroundStyle(on ? DS.text : DS.secondary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .overlay(alignment: .bottom) { Rectangle().fill(on ? DS.accent : .clear).frame(height: 2) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The look of a menu button, matching `DSButtonStyle`.
struct MenuFace<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(DS.font(13, .medium))
            .foregroundStyle(DS.text)
            .padding(.horizontal, 14)
            .frame(minWidth: 44, minHeight: 44)
            .card(radius: 12, border: DS.borderStrong)
            .contentShape(Rectangle())
    }
}

extension View {
    func dsMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

// MARK: - Player

/// Transport, the "who spoke when" track with the playhead and marked moments, and speed.
private struct PlayerBar: View {
    let call: CallRecord
    @ObservedObject var player: PlayerModel
    @ObservedObject var clock: PlayerClock
    let canPlay: Bool

    private var total: Double { max(call.meta.duration, call.turns.last?.end ?? 1, 1) }

    var body: some View {
        if canPlay || !call.pieces.isEmpty {
            HStack(spacing: 12) {
                if canPlay { transport }
                VStack(alignment: .leading, spacing: 8) {
                    strip
                    legend
                }
                if canPlay {
                    Text(Timecode.short(total)).font(DS.mono()).foregroundStyle(DS.tertiary).fixedSize()
                    speed
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .card()
        }
    }

    private var transport: some View {
        HStack(spacing: 8) {
            skip(-15, tr("На 15 секунд назад", "Back 15 seconds"))
            Button { player.toggle() } label: {
                Image(systemName: clock.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(DS.onAccent)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(DS.accent))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [.option])
            .help(tr("Слухати або пауза (⌥ пробіл)", "Play or pause (⌥ Space)"))
            .accessibilityLabel(clock.playing ? tr("Пауза", "Pause") : tr("Слухати", "Play"))
            skip(15, tr("На 15 секунд вперед", "Forward 15 seconds"))
            Text(Timecode.short(clock.time)).font(DS.mono(13, medium: true)).frame(minWidth: 48, alignment: .trailing)
        }
        .fixedSize()
    }

    private func skip(_ seconds: Double, _ label: String) -> some View {
        Button { player.seek(to: min(max(clock.time + seconds, 0), total)) } label: {
            Text(seconds < 0 ? "-15" : "+15")
                .font(DS.mono(12, medium: true))
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var strip: some View {
        GeometryReader { box in
            let width = box.size.width
            let x = { (seconds: Double) in width * CGFloat(min(seconds / total, 1)) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(DS.active)
                    .frame(height: 10)
                    .offset(y: 12)
                ForEach(Array(call.turns.enumerated()), id: \.offset) { _, turn in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(call.color(of: turn.speaker))
                        .frame(width: max(2, x(turn.end) - x(turn.start) - 2), height: 10)
                        .offset(x: x(turn.start), y: 12)
                }
                // One star per cluster, as in the list of moments: neighbours would overlap.
                ForEach(Array(Bookmarks.clusters(marks: call.meta.bookmarks ?? [], turns: call.turns) { call.name(of: $0) }
                    .map(\.start).enumerated()), id: \.offset) { _, mark in
                    Image(systemName: "star.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(DS.warning)
                        .offset(x: x(mark) - 5, y: 0)
                }
                if canPlay {
                    Rectangle().fill(DS.text)
                        .frame(width: 2, height: 18)
                        .offset(x: x(clock.time) - 1, y: 8)
                }
            }
            .frame(width: width, height: 28, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { point in
                guard canPlay else { return }
                player.play(from: total * Double(point.x / max(width, 1)))
            }
        }
        .frame(height: 28)
        .accessibilityElement()
        .accessibilityLabel(tr("Доріжка запису", "Recording timeline"))
        .accessibilityValue(Timecode.short(clock.time))
        .accessibilityAdjustableAction { direction in
            guard canPlay else { return }
            player.seek(to: min(max(clock.time + (direction == .increment ? 15 : -15), 0), total))
        }
    }

    private var legend: some View {
        let shares = call.stats?.shares ?? []
        return FlowRow(spacing: 14) {
            ForEach(call.speakers, id: \.self) { speaker in
                HStack(spacing: 6) {
                    Circle().fill(call.color(of: speaker)).frame(width: 8, height: 8)
                    Text(call.name(of: speaker)).font(DS.font(12)).lineLimit(1)
                    if let share = shares.first(where: { $0.id == speaker }) {
                        Text("\(Int((share.fraction * 100).rounded()))%").font(DS.mono()).foregroundStyle(DS.tertiary)
                    }
                }
            }
        }
    }

    private var speed: some View {
        Menu {
            ForEach([Float(1), 1.25, 1.5, 2], id: \.self) { rate in
                Button(Self.label(rate)) { player.setRate(rate) }
            }
        } label: {
            MenuFace { Text(Self.label(clock.rate)).font(DS.mono(12, medium: true)) }
        }
        .dsMenu()
        .accessibilityLabel(tr("Швидкість", "Playback speed"))
    }

    private static func label(_ rate: Float) -> String {
        var text = String(format: "%g", rate)
        if !text.contains(".") { text += ".0" }
        return text.replacingOccurrences(of: ".", with: tr(",", ".")) + "×"
    }
}

// MARK: - Transcript

@MainActor
private final class TranscriptSearch: ObservableObject {
    @Published var text = ""
    /// The compact list of marked moments is opened in full.
    @Published var allMoments = false
}

private struct Turn: Identifiable {
    let id: Int
    let segment: Segment
}

private struct TranscriptTab: View {
    let call: CallRecord
    @ObservedObject var player: PlayerModel
    /// The sidebar search: matches are highlighted and the first one is scrolled to.
    let query: String
    /// No room for the side column: marked moments go above the text.
    let narrow: Bool
    @StateObject private var search = TranscriptSearch()

    private var marks: [Bookmarks.Cluster] {
        Bookmarks.clusters(marks: call.meta.bookmarks ?? [], turns: call.turns) { call.name(of: $0) }
    }

    var body: some View {
        if call.pieces.isEmpty {
            // Calls transcribed before segments were kept: show the plain text.
            ScrollView {
                Text((try? String(contentsOf: call.layout.transcript, encoding: .utf8)) ?? tr("Розшифровки ще немає.", "No transcript yet."))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            let marks = self.marks
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 10) {
                    searchField
                    list
                }
                if !narrow, !marks.isEmpty {
                    moments(marks, compact: false).frame(width: 290)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(DS.tertiary).accessibilityHidden(true)
            TextField("", text: $search.text,
                      prompt: Text(tr("Пошук у цій розшифровці", "Search this transcript")).foregroundStyle(DS.tertiary))
                .textFieldStyle(.plain)
                .font(DS.font(13))
                .accessibilityLabel(tr("Пошук у цій розшифровці", "Search this transcript"))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .card(radius: 10, fill: .clear, border: DS.borderStrong)
    }

    private var list: some View {
        let turns = call.turns.enumerated().map { Turn(id: $0.offset, segment: $0.element) }
        let bookmarked = Bookmarks.highlights(turns: call.turns, bookmarks: call.meta.bookmarks ?? [])
        let own = search.text.trimmingCharacters(in: .whitespaces)
        let needle = own.isEmpty ? query.trimmingCharacters(in: .whitespaces) : own
        let firstMatch = needle.isEmpty ? nil : turns.first(where: {
            $0.segment.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        })
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    // Without a side column the moments scroll away with the text, so the
                    // transcript keeps the whole height.
                    if narrow, !marks.isEmpty { moments(marks, compact: true) }
                    ForEach(turns) { item in
                        row(item.segment, marked: bookmarked.contains(item.id), needle: needle).id(item.id)
                    }
                }
            }
            // Opened from a source of an answer: straight to that replica.
            .task(id: player.reveal) {
                guard let seconds = player.reveal,
                      let index = Bookmarks.turnIndex(at: seconds, in: call.turns) else { return }
                // The page is still being laid out, and a lazy list ignores a scroll that
                // comes too early: try again once it has settled.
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
                guard !Task.isCancelled else { return }
                withAnimation { proxy.scrollTo(firstMatch.id, anchor: .center) }
                player.seek(to: firstMatch.segment.start)
            }
        }
    }

    private func row(_ turn: Segment, marked: Bool, needle: String) -> some View {
        let name = call.name(of: turn.speaker)
        let color = call.color(of: turn.speaker)
        return HStack(alignment: .top, spacing: 12) {
            Avatar(name: name, color: color, size: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(DS.font(12, .semibold)).foregroundStyle(color)
                    if marked {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(DS.warning)
                            .accessibilityLabel(tr("Позначений момент", "Bookmarked moment"))
                    }
                }
                Text(Self.highlight(turn.text, needle))
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .frame(maxWidth: 680, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { player.play(from: turn.start) } label: {
                Text(Timecode.short(turn.start))
                    .font(DS.mono())
                    .foregroundStyle(DS.tertiary)
                    .frame(minWidth: 52, minHeight: 36, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Слухати звідси", "Play from here"))
            .accessibilityLabel(tr("Слухати з \(Timecode.string(turn.start))", "Play from \(Timecode.string(turn.start))"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .card(radius: 12, fill: marked ? DS.warning.opacity(0.06) : .clear,
              border: marked ? DS.warning.opacity(0.25) : .clear)
    }

    private func moments(_ rows: [Bookmarks.Cluster], compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(tr("Важливі моменти", "Important moments")).font(DS.title(15))
                Text("\(rows.count)").font(DS.mono()).foregroundStyle(DS.tertiary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            let content = VStack(alignment: .leading, spacing: 0) {
                let shown = compact && !search.allMoments ? Array(rows.prefix(2)) : rows
                ForEach(Array(shown.enumerated()), id: \.offset) { index, cluster in
                    if index > 0 { Rectangle().fill(DS.border).frame(height: 1) }
                    momentRow(cluster, lines: compact ? 1 : 2)
                }
            }
            if compact {
                content
                if rows.count > 2 {
                    Button(search.allMoments ? tr("Згорнути", "Show less") : tr("Ще \(rows.count - 2)", "\(rows.count - 2) more")) {
                        search.allMoments.toggle()
                    }
                    .buttonStyle(DSButtonStyle(height: 32))
                }
            } else {
                // Only as tall as the rows, scrolling when they do not fit.
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView { content }
                }
                Text(tr("Під час запису момент позначає \(HotKey.markShortcut).",
                        "While recording, \(HotKey.markShortcut) marks a moment."))
                    .font(DS.font(12))
                    .foregroundStyle(DS.tertiary)
            }
        }
        .padding(compact ? 12 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func momentRow(_ cluster: Bookmarks.Cluster, lines: Int) -> some View {
        Button { player.play(from: cluster.start) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Timecode.short(cluster.start))
                    .font(DS.mono(12, medium: true))
                    .foregroundStyle(DS.warning)
                    .frame(minWidth: 40, alignment: .leading)
                Text(cluster.preview.isEmpty ? cluster.speaker : cluster.preview)
                    .font(DS.font(13))
                    .lineLimit(lines)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Слухати з \(Timecode.short(cluster.start)), \(cluster.speaker): \(cluster.preview)",
                               "Play from \(Timecode.short(cluster.start)), \(cluster.speaker): \(cluster.preview)"))
    }

    private static func highlight(_ text: String, _ needle: String) -> AttributedString {
        var result = AttributedString(text)
        guard !needle.isEmpty else { return result }
        var from = result.startIndex
        while from < result.endIndex,
              let range = result[from...].range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            result[range].backgroundColor = DS.warning.opacity(0.35)
            from = range.upperBound
        }
        return result
    }
}
