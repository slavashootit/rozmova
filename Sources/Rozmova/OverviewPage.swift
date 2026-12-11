import Charts
import SwiftUI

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
    // The screenshot tool and demo folders get the finished page at once.
    @Published var shown = Prefs.isDemo
}

/// A title for a page, with a line under it.
struct PageTitle: View {
    let title: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(DS.title(26)).accessibilityAddTraits(.isHeader)
            if let note {
                Text(note).font(DS.font(13)).foregroundStyle(DS.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct OverviewView: View {
    @ObservedObject var library: CallLibrary
    @StateObject private var reveal = RevealModel()
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func appear(_ order: Int) -> Appear {
        Appear(shown: reveal.shown, order: order, reduce: reduce)
    }

    var body: some View {
        let overview = library.overview
        GeometryReader { box in
            let wide = box.size.width >= 900
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .bottom) {
                            PageTitle(title: tr("Огляд", "Overview"), note: library.historyNote).fixedSize()
                            Spacer(minLength: 16)
                            periods
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            PageTitle(title: tr("Огляд", "Overview"), note: library.historyNote)
                            periods
                        }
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
                        hero(overview, wide: wide, room: box.size.width - (wide ? 64 : 48)).modifier(appear(1))
                        metrics(overview, columns: wide ? 4 : 2).modifier(appear(2))
                        people(overview).modifier(appear(3))
                        pair(wide) {
                            apps(overview)
                            weekdays(overview)
                        }
                        .modifier(appear(4))
                        if overview.trend.count > 1 {
                            pair(wide) {
                                paceTrend(overview)
                                shareTrend(overview)
                            }
                            .modifier(appear(5))
                        }
                    }
                }
                .padding(.horizontal, wide ? 32 : 24)
                .padding(.vertical, 28)
            }
        }
        .onAppear { reveal.shown = true }
    }

    private func pair<Content: View>(_ wide: Bool, @ViewBuilder content: () -> Content) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
        return layout { content() }
    }

    private var periods: some View {
        HStack(spacing: 2) {
            ForEach(Period.allCases) { period in
                let on = library.period == period
                Button { library.period = period } label: {
                    Text(period.title)
                        .font(DS.font(13, on ? .semibold : .regular))
                        .foregroundStyle(on ? DS.onAccent : DS.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(RoundedRectangle(cornerRadius: 10).fill(on ? DS.accent : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .card(radius: 12, border: DS.borderStrong)
        .fixedSize()
    }

    // MARK: Total time and the days that make it

    /// `room` is the page's width inside its margins: the chart sits beside the total only while it fits there.
    private func hero(_ overview: Overview, wide: Bool, room: CGFloat) -> some View {
        let total = Format.minutes(overview.hours * 3600)
        let average = Int(overview.averageMinutes.rounded())
        let note = "\(Format.calls(overview.calls)) · " + tr("у середньому \(average) хв", "\(average) min on average")
        let figure = VStack(alignment: .leading, spacing: 6) {
            Text(tr("У розмовах", "In conversations")).font(DS.font(13)).foregroundStyle(DS.secondary)
            Text(total).font(DS.title(40)).monospacedDigit().lineLimit(1).fixedSize()
            Text(note).font(DS.font(13)).foregroundStyle(DS.secondary)
        }
        let bars = bars(overview)
        // Each day needs about 18 pt for its label, plus the scale and the card's padding.
        let beside = wide && room - 40 - 260 - 32 >= CGFloat(bars.count) * 18 + 70
        let layout = beside ? AnyLayout(HStackLayout(alignment: .top, spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
        return layout {
            figure.frame(minWidth: 260, alignment: .leading)
            ActivityChart(bars: bars, weeks: isDaily(overview))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var periodCalls: [CallRecord] {
        let start = library.period.start(now: Date(), calendar: MonthGrid.calendar)
        return library.calls.filter { !$0.isShort && (start == nil || $0.meta.started >= start!) }
    }

    /// Days while the history in view is short enough to show each one.
    private func isDaily(_ overview: Overview) -> Bool {
        let first = periodCalls.map(\.meta.started).min() ?? Date()
        return Date().timeIntervalSince(first) < 31 * 86_400
    }

    private func bars(_ overview: Overview) -> [ActivityChart.Bar] {
        let calendar = MonthGrid.calendar
        let day = DateFormatter()
        day.locale = L10n.locale
        guard isDaily(overview) else {
            day.dateFormat = overview.bucketUnit == .month ? "LLL" : tr("d.MM", "M/d")
            return overview.buckets.map {
                ActivityChart.Bar(date: $0.id, minutes: $0.hours * 60, label: day.string(from: $0.id), isCurrent: false)
            }
        }
        day.dateFormat = "d"
        let calls = periodCalls
        let first = calls.map(\.meta.started).min() ?? Date()
        // Whole weeks, Monday first, so each week reads as a group.
        guard let from = calendar.dateInterval(of: .weekOfYear, for: first)?.start,
              let until = calendar.dateInterval(of: .weekOfYear, for: Date())?.end else { return [] }
        var bars: [ActivityChart.Bar] = []
        var cursor = from
        while cursor < until {
            let seconds = calls.filter { calendar.isDate($0.meta.started, inSameDayAs: cursor) }
                .reduce(0) { $0 + $1.meta.duration }
            bars.append(ActivityChart.Bar(date: cursor, minutes: seconds / 60, label: day.string(from: cursor),
                                          isCurrent: calendar.isDateInToday(cursor)))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return bars
    }

    // MARK: Four numbers

    private func metrics(_ overview: Overview, columns: Int) -> some View {
        let share = overview.myShare.map { ($0 * 100).rounded() }
        let range = CallStats.paceRange
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: columns), spacing: 16) {
            metric(tr("Твоя частка розмови", "Your talk share"),
                   value: share.map { "\(Int($0))%" },
                   note: tr("від усього сказаного", "of everything said"),
                   badge: share.map { badge($0, in: 40...60, low: tr("менше норми", "below norm"), high: tr("більше норми", "above norm")) }) {
                if let share { NormScale(value: share, range: 40...60, limit: 100) }
            }
            metric(tr("Твій темп", "Your pace"),
                   value: overview.myPace.map { tr("\($0) сл/хв", "\($0) wpm") },
                   note: tr("комфортно", "comfortable") + " \(Int(range.lowerBound))–\(Int(range.upperBound))",
                   badge: overview.myPace.map { badge(Double($0), in: range, low: tr("повільніше норми", "slower than norm"), high: tr("швидше норми", "faster than norm")) }) {
                if let pace = overview.myPace { NormScale(value: Double(pace), range: range, limit: 200) }
            }
            metric(tr("Твоїх запитань", "Your questions"), value: "\(overview.questionsAsked)",
                   note: tr("за \(Format.calls(overview.calls))", "across \(Format.calls(overview.calls))"), badge: nil) { EmptyView() }
            metric(tr("Ти перебив", "You interrupted"), value: "\(overview.interruptions)",
                   note: tr("разів", overview.interruptions == 1 ? "time" : "times"), badge: nil) { EmptyView() }
        }
    }

    private func badge(_ value: Double, in range: ClosedRange<Double>, low: String, high: String) -> (String, Bool) {
        if range.contains(value) { return (tr("у нормі", "within norm"), true) }
        return (value < range.lowerBound ? low : high, false)
    }

    private func metric<Extra: View>(_ title: String, value: String?, note: String, badge: (String, Bool)?,
                                     @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(DS.font(12)).foregroundStyle(DS.secondary).lineLimit(1)
            Text(value ?? tr("немає даних", "no data"))
                .font(DS.title(value == nil ? 16 : 28))
                .monospacedDigit()
                .lineLimit(1)
                .frame(minHeight: 36, alignment: .leading)
            if let badge {
                let tint = badge.1 ? DS.ok : DS.warning
                Text(badge.0)
                    .font(DS.font(12, .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.14)))
            }
            Text(note).font(DS.font(12)).foregroundStyle(DS.tertiary).lineLimit(1)
            extra()
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading)
        .card()
    }

    // MARK: People, apps, weekdays

    private func block<Content: View>(_ title: String, _ subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { heading(title, subtitle) }
                VStack(alignment: .leading, spacing: 2) { heading(title, subtitle) }
            }
            content()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }

    @ViewBuilder
    private func heading(_ title: String, _ subtitle: String) -> some View {
        Text(title).font(DS.title(15)).accessibilityAddTraits(.isHeader)
        Text(subtitle).font(DS.font(12)).foregroundStyle(DS.tertiary)
    }

    private func bar(_ fraction: Double, _ color: Color) -> some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(DS.active)
                Capsule().fill(color).frame(width: max(8, box.size.width * CGFloat(fraction)))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func people(_ overview: Overview) -> some View {
        block(tr("Люди", "People"), tr("з ким найчастіше говориш", "who you talk to most")) {
            if overview.people.isEmpty {
                Text(tr("Тут з'являться люди, щойно ти впишеш їхні імена в дзвінку на вкладці «Учасники».",
                        "People show up here once you name them on a call's “Participants” tab."))
                    .foregroundStyle(DS.secondary)
            } else {
                let top = max(overview.people.map(\.minutes).max() ?? 1, 1)
                VStack(spacing: 4) {
                    ForEach(overview.people.prefix(8)) { person in
                        Button { library.selection = CallLibrary.peopleID } label: {
                            HStack(spacing: 12) {
                                Avatar(name: person.id, color: DS.color(forPerson: person.id), size: 28)
                                    .accessibilityHidden(true)
                                Text(person.id).frame(width: 130, alignment: .leading).lineLimit(1)
                                bar(person.minutes / top, DS.color(forPerson: person.id))
                                Text(tr("\(person.calls) дзв.", plural(person.calls, "call")) + " · \(Format.minutes(person.minutes * 60))")
                                    .font(DS.mono())
                                    .foregroundStyle(DS.secondary)
                                    .frame(width: 170, alignment: .trailing)
                            }
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(tr("Відкрити «Люди»", "Open “People”"))
                    }
                }
            }
        }
    }

    private func apps(_ overview: Overview) -> some View {
        let top = max(overview.apps.map(\.hours).max() ?? 1, 0.001)
        return block(tr("Програми", "Apps"), tr("час у дзвінках", "time on calls")) {
            VStack(spacing: 12) {
                ForEach(overview.apps) { app in
                    HStack(spacing: 12) {
                        Text(Labels.app(app.id)).font(DS.font(13)).lineLimit(1).frame(width: 100, alignment: .leading)
                        bar(app.hours / top, DS.appColor(app.id).opacity(0.75))
                        Text(Format.minutes(app.hours * 3600))
                            .font(DS.mono()).foregroundStyle(DS.secondary)
                            .frame(width: 84, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func weekdays(_ overview: Overview) -> some View {
        let top = max(overview.weekdays.map(\.calls).max() ?? 1, 1)
        return block(tr("Дні тижня", "Weekdays"), tr("кількість дзвінків", "number of calls")) {
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(overview.weekdays) { day in
                    VStack(spacing: 6) {
                        Text(day.calls > 0 ? "\(day.calls)" : " ").font(DS.mono()).foregroundStyle(DS.secondary)
                        RoundedRectangle(cornerRadius: 5)
                            .fill(day.calls > 0 ? DS.accent : DS.active)
                            .frame(height: day.calls > 0 ? 90 * CGFloat(day.calls) / CGFloat(top) : 3)
                        Text(day.label).font(DS.font(12)).foregroundStyle(DS.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.label): \(Format.calls(day.calls))")
                }
            }
            .frame(height: 134, alignment: .bottom)
        }
    }

    // MARK: Trends

    private func paceTrend(_ overview: Overview) -> some View {
        let points = overview.trend.compactMap { point in point.pace.map { (point.id, Double($0)) } }
        return block(tr("Твій темп", "Your pace"), tr("слів за хвилину, по дзвінках", "words per minute, by call")) {
            trend(points, comfort: CallStats.paceRange, domain: 0...max(200, (points.map(\.1).max() ?? 0) * 1.15), unit: "")
        }
    }

    private func shareTrend(_ overview: Overview) -> some View {
        let points = overview.trend.compactMap { point in point.share.map { (point.id, $0 * 100) } }
        return block(tr("Твоя частка розмови", "Your talk share"), tr("%, по дзвінках", "%, by call")) {
            trend(points, comfort: 40...60, domain: 0...100, unit: "%")
        }
    }

    private func trend(_ points: [(Date, Double)], comfort: ClosedRange<Double>, domain: ClosedRange<Double>, unit: String) -> some View {
        Chart {
            RectangleMark(yStart: .value("", comfort.lowerBound), yEnd: .value("", comfort.upperBound))
                .foregroundStyle(DS.ok.opacity(0.08))
                .annotation(position: .overlay, alignment: .topLeading) {
                    Text(tr("комфортно", "comfortable")).font(DS.font(12)).foregroundStyle(DS.ok).padding(.leading, 4)
                }
            ForEach(points, id: \.0) { date, value in
                LineMark(x: .value(tr("Дата", "Date"), date), y: .value(tr("Значення", "Value"), value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(DS.accent)
                PointMark(x: .value(tr("Дата", "Date"), date), y: .value(tr("Значення", "Value"), value))
                    .foregroundStyle(DS.accent)
            }
            if let last = points.last {
                PointMark(x: .value(tr("Дата", "Date"), last.0), y: .value(tr("Значення", "Value"), last.1))
                    .foregroundStyle(DS.text)
                    .annotation(position: .top, alignment: .trailing) {
                        Text("\(Int(last.1.rounded()))\(unit)").font(DS.mono(12, medium: true))
                    }
            }
        }
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(DS.border)
                AxisValueLabel().font(DS.mono()).foregroundStyle(DS.tertiary)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(DS.mono()).foregroundStyle(DS.tertiary)
            }
        }
        .frame(height: 170)
    }
}

/// Minutes per day (or per week / month for a long history), with a grid and week totals.
private struct ActivityChart: View {
    struct Bar: Identifiable {
        let date: Date
        let minutes: Double
        let label: String
        let isCurrent: Bool
        var id: Date { date }
    }

    let bars: [Bar]
    /// Daily bars: split into weeks, each with its total.
    let weeks: Bool

    private var step: Double {
        let top = bars.map(\.minutes).max() ?? 0
        return [15, 30, 60, 120, 300, 600, 1200, 3000].first { $0 * 2 >= top * 1.05 } ?? (top / 2).rounded(.up)
    }

    private var groups: [[Bar]] {
        guard weeks else { return [bars] }
        return stride(from: 0, to: bars.count, by: 7).map { Array(bars[$0..<min($0 + 7, bars.count)]) }
    }

    private let height: CGFloat = 100

    var body: some View {
        let limit = step * 2
        // Value and day labels only while there is room for them.
        let roomy = bars.count <= 16
        let sparse = max(1, bars.count / 12)
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing) {
                Text(label(limit))
                Spacer()
                Text(label(step))
                Spacer()
                Text("0")
            }
            .font(DS.mono())
            .foregroundStyle(DS.tertiary)
            .frame(height: height + 14)
            .padding(.top, weeks ? 26 : 8)
            .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                    VStack(spacing: 6) {
                        if weeks { weekTitle(group) }
                        HStack(alignment: .bottom, spacing: 4) {
                            ForEach(group) { bar in
                                VStack(spacing: 4) {
                                    Spacer(minLength: 0)
                                    if roomy, bar.minutes > 0 {
                                        Text("\(Int(bar.minutes.rounded()))").font(DS.mono()).fixedSize()
                                    }
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(bar.minutes > 0 ? DS.accent.opacity(bar.isCurrent ? 1 : 0.7) : DS.active)
                                        .frame(maxWidth: 22)
                                        .frame(height: bar.minutes > 0 ? max(3, height * CGFloat(bar.minutes / limit)) : 2)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: height + 20)
                                .help("\(Format.shortDay(bar.date)): \(Format.minutes(bar.minutes * 60))")
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(Format.shortDay(bar.date)): \(Format.minutes(bar.minutes * 60))")
                            }
                        }
                        .background(alignment: .bottom) {
                            VStack(spacing: 0) {
                                Rectangle().fill(DS.border).frame(height: 1)
                                Spacer()
                                Rectangle().fill(DS.border).frame(height: 1)
                                Spacer()
                                Rectangle().fill(DS.borderStrong).frame(height: 1)
                            }
                            .frame(height: height)
                        }
                        HStack(spacing: 4) {
                            ForEach(Array(group.enumerated()), id: \.element.id) { position, bar in
                                Text((index * 7 + position) % (roomy ? 1 : sparse) == 0 ? bar.label : " ")
                                    .font(DS.mono(12, medium: bar.isCurrent))
                                    .foregroundStyle(bar.isCurrent ? DS.text : DS.tertiary)
                                    // Shrinks instead of widening the page past a narrow window.
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func weekTitle(_ group: [Bar]) -> some View {
        let total = group.reduce(0) { $0 + $1.minutes }
        let range = group.first.map { first in
            "\(Format.dayMonth(first.date)) – \(Format.dayMonth(group.last?.date ?? first.date))"
        } ?? ""
        // Only when a few weeks share the width.
        return Text(groups.count <= 2 ? "\(range) · \(Format.minutes(total * 60))" : Format.minutes(total * 60))
            .font(DS.mono())
            .foregroundStyle(DS.tertiary)
            .lineLimit(1)
            .frame(height: 16)
    }

    private func label(_ minutes: Double) -> String {
        Format.minutes(minutes * 60).replacingOccurrences(of: tr(" 0 хв", " 0 min"), with: "")
    }
}
