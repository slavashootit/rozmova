import SwiftUI

/// The 272-point column: record, search, pages, calls by week, settings.
struct Sidebar: View {
    @ObservedObject var library: CallLibrary
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                brand
                recordButton.padding(.bottom, 6)
                search.padding(.bottom, 6)
                page(CallLibrary.overviewID, "chart.bar", tr("Огляд", "Overview"))
                page(CallLibrary.calendarID, "calendar", tr("Календар", "Calendar"))
                page(CallLibrary.peopleID, "person.2", tr("Люди", "People"))
                page(CallLibrary.askID, "magnifyingglass", tr("Спитай дзвінки", "Ask your calls"))
            }
            .padding(.horizontal, 12)
            calls
            footer
        }
        .padding(.top, 18)
        .frame(width: 272)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DS.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(DS.border).frame(width: 1) }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.accent)
                .accessibilityHidden(true)
            Text(tr("Розмова", "Rozmova")).font(DS.title(18))
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private var recordButton: some View {
        Button { library.onToggleRecording() } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: library.recording ? 2 : 5)
                    .fill(DS.record)
                    .frame(width: 10, height: 10)
                Text(library.recording ? tr("Зупинити запис", "Stop recording") : tr("Записати", "Record"))
                    .font(DS.font(14, .semibold))
                Spacer()
                if Prefs.hotKey {
                    Text(HotKey.recordShortcut).font(DS.mono()).foregroundStyle(DS.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .card(radius: 12, border: library.recording ? DS.record.opacity(0.6) : DS.borderStrong)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(DS.tertiary).accessibilityHidden(true)
            TextField("", text: $library.query,
                      prompt: Text(tr("Пошук у розмовах", "Search conversations")).foregroundStyle(DS.tertiary))
                .textFieldStyle(.plain)
                .font(DS.font(13))
                .focused($searching)
                .onExitCommand { library.query = "" }
                .accessibilityLabel(tr("Пошук у розмовах", "Search conversations"))
            if library.query.isEmpty {
                Text("⌘F").font(DS.mono()).foregroundStyle(DS.tertiary)
            } else {
                Button { library.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.tertiary)
                    .accessibilityLabel(tr("Очистити пошук", "Clear search"))
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 40)
        .card(radius: 10, fill: .clear, border: searching ? DS.accent : DS.borderStrong)
        .background {
            Button("") { searching = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func page(_ id: String, _ icon: String, _ title: String) -> some View {
        let on = library.selection == id
        return Button {
            if id == CallLibrary.askID { library.openAskPage() } else { library.selection = id }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(on ? DS.accent : DS.tertiary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title).font(DS.font(14, on ? .semibold : .regular))
                    .foregroundStyle(on ? DS.text : DS.secondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? DS.active : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var calls: some View {
        let searchingNow = !library.query.trimmingCharacters(in: .whitespaces).isEmpty
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if library.processing > 0 {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(tr("Розшифровую запис…", "Transcribing…")).font(DS.font(13)).foregroundStyle(DS.secondary)
                        }
                        .padding(10)
                    }
                    ForEach(library.weeks) { week in
                        header(week.id)
                        ForEach(week.calls) { call in row(call, snippet: library.snippet(for: call)) }
                    }
                    if searchingNow, library.weeks.isEmpty {
                        Text(tr("Нічого не знайдено", "Nothing found"))
                            .font(DS.font(13)).foregroundStyle(DS.secondary).padding(10)
                    }
                    if !searchingNow, !library.shortCalls.isEmpty {
                        Button { library.showShort.toggle() } label: {
                            HStack(spacing: 6) {
                                Image(systemName: library.showShort ? "chevron.down" : "chevron.right")
                                Text(tr("Короткі записи · \(library.shortCalls.count)",
                                        "Short recordings · \(library.shortCalls.count)"))
                                Spacer()
                            }
                            .font(DS.font(13))
                            .foregroundStyle(DS.secondary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if library.showShort {
                            ForEach(library.shortCalls) { call in row(call, snippet: nil) }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            // The arrow keys walk the calls, as they did in the system list.
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                let ids = library.weeks.flatMap { $0.calls.map(\.id) }
                guard !ids.isEmpty, direction == .up || direction == .down else { return }
                let current = ids.firstIndex(of: library.selection ?? "")
                let next = current.map { direction == .down ? min($0 + 1, ids.count - 1) : max($0 - 1, 0) } ?? 0
                library.selection = ids[next]
                proxy.scrollTo(ids[next])
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title.uppercased(with: L10n.locale))
            .font(DS.font(12, .semibold))
            .kerning(0.4)
            .foregroundStyle(DS.tertiary)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ call: CallRecord, snippet: String?) -> some View {
        let on = library.selection == call.id
        return Button { library.selection = call.id } label: {
            HStack(spacing: 10) {
                AppBadge(app: call.meta.app, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(call.title).font(DS.font(13, .semibold)).lineLimit(1)
                    Text(snippet ?? Format.dayTime(call.meta.started))
                        .font(DS.font(12))
                        .foregroundStyle(DS.secondary)
                        .lineLimit(snippet == nil ? 1 : 2)
                }
                Spacer(minLength: 4)
                Text(Format.minutes(call.meta.duration))
                    .font(DS.mono())
                    .foregroundStyle(DS.tertiary)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? DS.active : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .id(call.id)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Button { library.onOpenSettings() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape").foregroundStyle(DS.tertiary).frame(width: 18).accessibilityHidden(true)
                    Text(tr("Налаштування", "Settings")).foregroundStyle(DS.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) {
                Circle().fill(Prefs.autoMode == .off ? DS.tertiary : DS.accent).frame(width: 8, height: 8)
                Text(autoStatus).font(DS.font(12)).foregroundStyle(DS.secondary).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 10).fill(DS.card))
            .accessibilityElement(children: .combine)
        }
        .padding(12)
    }

    private var autoStatus: String {
        switch Prefs.autoMode {
        case .auto: return tr("Автозапис дзвінків увімкнено", "Auto-recording is on")
        case .ask: return tr("Перед записом запитую", "I ask before recording")
        case .off: return tr("Автозапис вимкнено", "Auto-recording is off")
        }
    }
}
