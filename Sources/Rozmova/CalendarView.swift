import AppKit
import SwiftUI

/// One thing on a day: a recorded call, or a Calendar meeting that has no recording.
enum DayItem: Identifiable {
    case call(CallRecord)
    case meeting(CalEvent)

    var id: String {
        switch self {
        case .call(let call): return "call-" + call.id
        case .meeting(let event): return "event-" + event.id
        }
    }

    var start: Date {
        switch self {
        case .call(let call): return call.meta.started
        case .meeting(let event): return event.start
        }
    }
}

/// The days shown for a month: whole weeks, Monday first.
struct MonthGrid {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = L10n.locale
        calendar.firstWeekday = 2
        return calendar
    }

    let first: Date
    let days: [Date]

    init(month: Date) {
        let calendar = Self.calendar
        first = calendar.dateInterval(of: .month, for: month)?.start ?? calendar.startOfDay(for: month)
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let cells = (lead + count + 6) / 7 * 7
        let start = calendar.date(byAdding: .day, value: -lead, to: first) ?? first
        days = (0..<cells).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    var start: Date { days.first ?? first }
    var end: Date { Self.calendar.date(byAdding: .day, value: 1, to: days.last ?? first) ?? first }

    func contains(_ day: Date) -> Bool {
        Self.calendar.isDate(day, equalTo: first, toGranularity: .month)
    }

    var title: String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: first).capitalizedFirst
    }
}

/// "Календар" in the dashboard: a month of calls, with meetings from macOS Calendar next to them.
struct CalendarView: View {
    @ObservedObject var library: CallLibrary
    @ObservedObject var events: CalendarEvents

    private static var weekdays: [String] { Overview.weekdayLabels }

    var body: some View {
        let grid = MonthGrid(month: library.month)
        let items = Self.items(grid: grid, calls: library.calls, events: events)
        let monthCalls = library.calls.filter { grid.contains($0.meta.started) }
        let planned = items.values.joined().filter { item in
            if case .meeting(let event) = item { return grid.contains(event.start) && event.end > Date() }
            return false
        }.count
        GeometryReader { box in
            let wide = box.size.width >= 900
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(grid, calls: monthCalls, planned: planned)
                    if !events.hasAccess {
                        connect
                    }
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                    layout {
                        VStack(alignment: .leading, spacing: 10) {
                            month(grid, items: items)
                            legend
                        }
                        if let day = library.day {
                            agenda(day, items: items[MonthGrid.calendar.startOfDay(for: day)] ?? Self.items(for: day, library: library, events: events))
                                .frame(width: wide ? 290 : nil)
                        }
                    }
                }
                .padding(.horizontal, wide ? 32 : 24)
                .padding(.vertical, 28)
            }
        }
        // Access may have been switched on in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            events.refresh()
        }
    }

    private func month(_ grid: MonthGrid, items: [Date: [DayItem]]) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Self.weekdays, id: \.self) { name in
                    Text(name)
                        .font(DS.font(12))
                        .foregroundStyle(DS.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 8)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(grid.days, id: \.self) { day in
                    DayCell(day: day,
                            inMonth: grid.contains(day),
                            selected: library.day.map { MonthGrid.calendar.isDate($0, inSameDayAs: day) } ?? false,
                            items: items[MonthGrid.calendar.startOfDay(for: day)] ?? [],
                            library: library)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(DS.appColor("Zoom").opacity(0.3)).frame(width: 14, height: 10)
                Text(tr("записаний дзвінок", "recorded call"))
            }
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(DS.appColor("Zoom"), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .frame(width: 14, height: 10)
                Text(tr("подія з календаря", "calendar event"))
            }
        }
        .font(DS.font(12))
        .foregroundStyle(DS.secondary)
    }

    private func header(_ grid: MonthGrid, calls: [CallRecord], planned: Int) -> some View {
        var parts: [String] = []
        if !calls.isEmpty {
            parts.append(Format.calls(calls.count))
            parts.append(Format.minutes(calls.reduce(0) { $0 + $1.meta.duration }))
        }
        if planned > 0 { parts.append(tr("заплановано: \(planned)", "\(planned) planned")) }
        return HStack(alignment: .bottom, spacing: 12) {
            PageTitle(title: grid.title, note: parts.isEmpty ? nil : parts.joined(separator: " · "))
            Spacer()
            HStack(spacing: 8) {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .help(tr("Попередній місяць", "Previous month"))
                    .accessibilityLabel(tr("Попередній місяць", "Previous month"))
                Button(tr("Сьогодні", "Today")) {
                    library.month = Date()
                    library.day = Date()
                }
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .help(tr("Наступний місяць", "Next month"))
                    .accessibilityLabel(tr("Наступний місяць", "Next month"))
            }
            .buttonStyle(.ds)
        }
    }

    private func shift(_ months: Int) {
        let month = MonthGrid.calendar.date(byAdding: .month, value: months, to: MonthGrid(month: library.month).first) ?? Date()
        library.month = month
        library.day = MonthGrid(month: month).contains(Date()) ? Date() : nil
    }

    private var connect: some View {
        Card(tr("Зустрічі з Календаря macOS", "Meetings from macOS Calendar"), subtitle: nil) {
            Text(tr("Підключи Календар, і зустрічі з'являться поруч із дзвінками, а записи отримають назви подій замість «Дзвінок у Zoom». Rozmova лише читає календар і нічого в ньому не змінює.",
                    "Connect Calendar to see meetings next to your calls and name recordings after events instead of “Call in Zoom”. Rozmova only reads the calendar and never changes it."))
                .foregroundStyle(DS.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(events.canAsk ? tr("Підключити Календар", "Connect Calendar") : tr("Відкрити налаштування приватності", "Open Privacy Settings")) {
                if events.canAsk {
                    Task {
                        await events.requestAccess()
                        library.reload()
                    }
                } else {
                    events.openPrivacySettings()
                }
            }
            .buttonStyle(.dsPrimary)
        }
    }

    private func agenda(_ day: Date, items: [DayItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                if MonthGrid.calendar.isDateInToday(day) {
                    Text(tr("Сьогодні", "Today")).font(DS.font(12)).foregroundStyle(DS.secondary)
                }
                Text(Self.dayHeading(day)).font(DS.title(16)).accessibilityAddTraits(.isHeader)
            }
            if items.isEmpty {
                Text(tr("У цей день нічого немає.", "Nothing on this day.")).font(DS.font(13)).foregroundStyle(DS.secondary)
            }
            ForEach(items) { item in
                switch item {
                case .call(let call): callCard(call)
                case .meeting(let event): meetingCard(event)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func callCard(_ call: CallRecord) -> some View {
        Button { library.selection = call.id } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(DS.appColor(call.meta.app)).frame(width: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(call.title).font(DS.font(14, .semibold)).multilineTextAlignment(.leading)
                    Text("\(Format.timeRange(call.meta.started, call.meta.duration)) · \(Format.minutes(call.meta.duration))")
                        .font(DS.mono()).foregroundStyle(DS.secondary)
                    if !call.speakers.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(call.speakers.prefix(6), id: \.self) { speaker in
                                Avatar(name: call.name(of: speaker), color: call.color(of: speaker), size: 24)
                            }
                        }
                        .accessibilityLabel(call.speakers.map { call.name(of: $0) }.joined(separator: ", "))
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").foregroundStyle(DS.tertiary).accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(DS.active))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func meetingCard(_ event: CalEvent) -> some View {
        let past = event.end < Date()
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: event.color)).frame(width: 4)
            VStack(alignment: .leading, spacing: 6) {
                Text(Labels.eventTitle(event.title)).font(DS.font(14, .semibold))
                Text(Format.timeRange(event.start, event.end.timeIntervalSince(event.start)) + " · " + event.calendar)
                    .font(DS.mono()).foregroundStyle(DS.secondary)
                // Offline events are just shown: there was nothing to record.
                if let link = event.onlineLink {
                    if past {
                        Text(tr("не записано", "not recorded")).font(DS.font(12)).foregroundStyle(DS.tertiary)
                    } else {
                        Text(Prefs.autoMode == .auto
                                ? tr("Запис почнеться сам, коли приєднаєшся", "Recording starts by itself when you join")
                                : Prefs.autoMode == .ask
                                    ? tr("Коли приєднаєшся, Rozmova запропонує запис", "Rozmova will offer to record when you join")
                                    : tr("Автозапис вимкнено", "Auto-recording is off"))
                            .font(DS.font(12)).foregroundStyle(DS.secondary)
                        Button(tr("Приєднатися", "Join")) { NSWorkspace.shared.open(link) }
                            .buttonStyle(.dsPrimary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private static func dayHeading(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateFormat = tr("EEEE, d MMMM", "EEEE, MMMM d")
        return formatter.string(from: day).capitalizedFirst
    }

    // MARK: - Data

    /// Calls and unrecorded meetings of the visible weeks, by day.
    @MainActor
    private static func items(grid: MonthGrid, calls: [CallRecord], events: CalendarEvents) -> [Date: [DayItem]] {
        _ = events.revision
        let shown = calls.filter { $0.meta.started >= grid.start && $0.meta.started < grid.end }
        return group(calls: shown, meetings: events.events(from: grid.start, to: grid.end))
    }

    /// For a selected day outside the visible weeks.
    @MainActor
    private static func items(for day: Date, library: CallLibrary, events: CalendarEvents) -> [DayItem] {
        let start = MonthGrid.calendar.startOfDay(for: day)
        let end = MonthGrid.calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return group(calls: library.calls(onDay: day), meetings: events.events(from: start, to: end))[start] ?? []
    }

    /// A meeting that has a call recorded during it is shown as that call only.
    private static func group(calls: [CallRecord], meetings: [CalEvent]) -> [Date: [DayItem]] {
        let recorded = Set(calls.compactMap { call in
            CalendarEvents.best(start: call.meta.started, duration: call.meta.duration, among: meetings)?.id
        })
        let all = calls.map(DayItem.call) + meetings.filter { !recorded.contains($0.id) }.map(DayItem.meeting)
        return Dictionary(grouping: all) { MonthGrid.calendar.startOfDay(for: $0.start) }
            .mapValues { $0.sorted { $0.start < $1.start } }
    }
}

private struct DayCell: View {
    let day: Date
    let inMonth: Bool
    let selected: Bool
    let items: [DayItem]
    @ObservedObject var library: CallLibrary

    private static let limit = 2

    var body: some View {
        let isToday = MonthGrid.calendar.isDateInToday(day)
        VStack(alignment: .leading, spacing: 4) {
            Button { library.day = day } label: {
                Text("\(MonthGrid.calendar.component(.day, from: day))")
                    .font(DS.mono(12, medium: isToday))
                    .foregroundStyle(isToday ? DS.onAccent : (inMonth ? DS.text : DS.tertiary.opacity(0.7)))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(isToday ? DS.accent : Color.clear))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Format.day(day))
            .accessibilityAddTraits(selected ? .isSelected : [])
            ForEach(items.prefix(Self.limit)) { item in
                line(item)
            }
            if items.count > Self.limit {
                Text(tr("ще \(items.count - Self.limit)", "\(items.count - Self.limit) more"))
                    .font(DS.font(12))
                    .foregroundStyle(DS.secondary)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
        .card(radius: 12, fill: inMonth ? DS.card : .clear, border: selected ? DS.accent : DS.border)
        .contentShape(Rectangle())
        .onTapGesture { library.day = day }
    }

    /// Time over title: a narrow cell still shows two lines of the name.
    private func chip(time: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(time).font(DS.mono()).foregroundStyle(DS.secondary)
            Text(title).font(DS.font(12)).lineLimit(items.count > 1 ? 1 : 3).multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func line(_ item: DayItem) -> some View {
        switch item {
        case .call(let call):
            Button { library.selection = call.id } label: {
                chip(time: Self.time(call.meta.started), title: call.title)
                    .background(RoundedRectangle(cornerRadius: 6).fill(DS.appColor(call.meta.app).opacity(0.18)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(call.title), \(Format.timeRange(call.meta.started, call.meta.duration))")
        case .meeting(let event):
            chip(time: Self.time(event.start), title: Labels.eventTitle(event.title))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color(nsColor: event.color).opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .help("\(Labels.eventTitle(event.title)), \(event.calendar)" + (event.isOnline ? tr(", онлайн", ", online") : ""))
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }
}

extension String {
    /// "жовтень 2026" -> "Жовтень 2026"
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
