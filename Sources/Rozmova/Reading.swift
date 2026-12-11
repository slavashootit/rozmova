import AppKit
import SwiftUI

/// "Ask your calls" on the wide side: a reading column, not a sidebar note.
struct AskPage: View {
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: tr("Спитай дзвінки", "Ask your calls"),
                              note: tr("Шукаю в розшифровках і звітах на цьому Маці. ", "Searches transcripts and reports on this Mac. ")
                                  + AskCalls.privacyLine(provider: AIProvider.current))
                    field
                    if library.askBusy {
                        busy
                    } else if let answer = library.askAnswer {
                        answerBody(answer)
                    } else {
                        suggestions
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "rozmova-cite", let host = url.host, let number = Int(host) else {
                    return .systemAction
                }
                withAnimation { proxy.scrollTo("src-\(number)", anchor: .center) }
                return .handled
            })
        }
    }

    private var placeholder: String {
        library.askAnswer == nil
            ? tr("Спитай свої дзвінки…", "Ask your calls…")
            : tr("Наступне питання…", "Next question…")
    }

    private var field: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DS.accent)
                .accessibilityHidden(true)
            TextField("", text: $library.askQuery, prompt: Text(placeholder).foregroundStyle(DS.tertiary))
                .textFieldStyle(.plain)
                .font(DS.font(15))
                .onSubmit { library.askCalls() }
                .accessibilityLabel(tr("Питання до дзвінків", "Question for your calls"))
            Button(tr("Спитати ↵", "Ask ↵")) { library.askCalls() }
                .buttonStyle(.dsPrimary)
                .disabled(library.askQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .card(border: DS.borderStrong)
        .disabled(library.askBusy)
    }

    private var busy: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(library.askedQuestion).font(DS.title(18))
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(tr("Шукаю в дзвінках…", "Searching your calls…")).foregroundStyle(DS.secondary)
                Spacer()
                Button(tr("Скасувати", "Cancel")) { library.cancelAsk() }
                    .buttonStyle(.ds)
            }
        }
        .padding(18)
        .card()
    }

    private static var examples: [String] {
        [tr("Про що ми домовились минулого разу?", "What did we agree on last time?"),
         tr("Що я обіцяв зробити?", "What did I promise to do?"),
         tr("Які питання лишились відкритими?", "Which questions are still open?"),
         tr("Коли говорили про бюджет?", "When did we talk about the budget?")]
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Спробуй запитати", "Try asking")).font(DS.font(12)).foregroundStyle(DS.secondary)
                FlowRow(spacing: 8) {
                    ForEach(Self.examples, id: \.self) { example in
                        Button { ask(example) } label: {
                            Text(example)
                                .font(DS.font(13))
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .card(radius: 16, fill: .clear, border: DS.borderStrong)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if !library.recentQuestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Нещодавні питання", "Recent questions")).font(DS.font(12)).foregroundStyle(DS.secondary)
                    ForEach(library.recentQuestions) { recent in
                        Button { ask(recent.text) } label: {
                            HStack {
                                Text(recent.text).lineLimit(1)
                                Spacer()
                                Text(Format.dayTime(recent.date)).font(DS.mono()).foregroundStyle(DS.tertiary)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .card(radius: 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func ask(_ question: String) {
        library.askQuery = question
        library.askCalls()
    }

    @ViewBuilder
    private func answerBody(_ answer: AskCalls.Answer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(library.askedQuestion)
                .font(DS.title(18))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !answer.text.isEmpty {
                ReadingBlocks(text: answer.text, hits: answer.hits)
                    .textSelection(.enabled)
                    .foregroundStyle(answer.fromModel ? DS.text : DS.warning)
            }
            if answer.hits.isEmpty {
                Text(tr("Нічого схожого в дзвінках не знайшлося. Спробуй інші слова.",
                        "Nothing similar turned up in your calls. Try other words."))
                    .foregroundStyle(DS.secondary)
            }
            HStack(spacing: 8) {
                if !answer.text.isEmpty {
                    Button(tr("Скопіювати відповідь", "Copy answer")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(AnswerCite.normalized(answer.text, hits: answer.hits), forType: .string)
                    }
                }
                Button(tr("Нове питання", "New question")) { library.resetAsk() }
            }
            .buttonStyle(DSButtonStyle(height: 40))
            .padding(.top, 4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        if !answer.hits.isEmpty {
            Text(tr("Звідки це", "Sources"))
                .font(DS.title(16))
                .accessibilityAddTraits(.isHeader)
            let groups = AskSources.groups(hits: answer.hits) { id in
                library.calls.first { $0.id == id }.map {
                    "\(Format.shortDay($0.meta.started)) · \(Format.timeRange($0.meta.started, $0.meta.duration))"
                } ?? ""
            }
            ForEach(groups) { group in
                sourceCard(group)
            }
        }
    }

    private func sourceCard(_ group: AskSources.Group) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(group.title)
                    .font(DS.font(14, .semibold))
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(group.date)
                    .font(DS.mono())
                    .foregroundStyle(DS.tertiary)
            }
            ForEach(group.passages) { passage in
                Button { open(passage.hit) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(passage.number)")
                            .font(DS.mono(12, medium: true))
                            .foregroundStyle(DS.accent)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(DS.accent.opacity(0.16)))
                        VStack(alignment: .leading, spacing: 3) {
                            if passage.hit.isReport {
                                Text(tr("Звіт", "Report"))
                                    .font(DS.font(13, .semibold))
                            } else {
                                HStack(spacing: 8) {
                                    Text(passage.hit.speaker)
                                        .font(DS.font(12, .semibold))
                                        .foregroundStyle(DS.color(forPerson: passage.hit.speaker))
                                        .lineLimit(1)
                                    Text(when(passage.hit))
                                        .font(DS.mono())
                                        .foregroundStyle(DS.tertiary)
                                }
                            }
                            Text(passage.hit.text)
                                .font(DS.font(13))
                                .foregroundStyle(DS.secondary)
                                .lineLimit(4)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: passage.hit.isReport ? "doc.text" : "play.fill")
                            .foregroundStyle(DS.accent)
                            .frame(width: 36, height: 36)
                            .overlay(Circle().strokeBorder(DS.borderStrong))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id("src-\(passage.number)")
                .accessibilityLabel(sourceLabel(passage, title: group.title))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 14)
    }

    private func when(_ hit: AskCalls.Hit) -> String {
        hit.isReport ? tr("звіт", "report") : Timecode.short(hit.start)
    }

    private func sourceLabel(_ passage: AskSources.Passage, title: String) -> String {
        tr("Джерело \(passage.number), \(title), \(when(passage.hit)). \(passage.hit.speaker). \(passage.hit.text)",
           "Source \(passage.number), \(title), \(when(passage.hit)). \(passage.hit.speaker). \(passage.hit.text)")
    }

    private func open(_ hit: AskCalls.Hit) {
        let same = library.selection == hit.callID
        if hit.isReport {
            player.tab = .analysis
            player.cue = nil
        } else {
            player.tab = .transcript
            player.cue = hit.start
            player.reveal = hit.start
        }
        library.selection = hit.callID
        if same {
            player.load(player.url)
        }
    }
}

/// Headings, lists and paragraphs with room to read. Citations are small numbered links.
private struct ReadingBlocks: View {
    let text: String
    let hits: [AskCalls.Hit]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                row(block, isFirst: index == 0)
            }
        }
    }

    private enum Block {
        case gap
        case heading(Int, String)
        case bullet(String)
        case number(String, String)
        case paragraph(String)
        case rule
    }

    private var blocks: [Block] {
        var result: [Block] = []
        for raw in text.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let block: Block
            if trimmed.isEmpty {
                block = .gap
            } else if trimmed == "---" {
                block = .rule
            } else if trimmed.hasPrefix("### ") {
                block = .heading(3, String(trimmed.dropFirst(4)))
            } else if trimmed.hasPrefix("## ") {
                block = .heading(2, String(trimmed.dropFirst(3)))
            } else if trimmed.hasPrefix("# ") {
                block = .heading(1, String(trimmed.dropFirst(2)))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                block = .bullet(String(trimmed.dropFirst(2)))
            } else if let item = Self.numbered(trimmed) {
                block = .number(item.0, item.1)
            } else {
                block = .paragraph(trimmed)
            }
            if case .gap = block, case .gap = result.last { continue }
            result.append(block)
        }
        return result
    }

    @ViewBuilder
    private func row(_ block: Block, isFirst: Bool) -> some View {
        switch block {
        case .gap:
            Color.clear.frame(height: 8)
        case .rule:
            Divider().padding(.vertical, 8)
        case .heading(let level, let title):
            Text(attributed(title))
                .font(DS.title(level == 1 ? 18 : level == 2 ? 16 : 15))
                .padding(.top, isFirst ? 0 : level == 3 ? 14 : 20)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
        case .bullet(let body):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("•")
                    .foregroundStyle(.secondary)
                    .frame(width: 16, alignment: .trailing)
                Text(attributed(body))
                    .font(DS.font(14))
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 6)
        case .number(let label, let body):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label)
                    .font(DS.mono(13, medium: true))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22, alignment: .trailing)
                Text(attributed(body))
                    .font(DS.font(14))
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 8)
        case .paragraph(let body):
            Text(attributed(body))
                .font(DS.font(14))
                .lineSpacing(5)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func attributed(_ string: String) -> AttributedString {
        var result = AttributedString()
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        for piece in AnswerCite.pieces(in: string, hits: hits) {
            switch piece {
            case .text(let value):
                if let parsed = try? AttributedString(markdown: value, options: options) {
                    result += parsed
                } else {
                    result += AttributedString(value)
                }
            case .marker(let number):
                var container = AttributeContainer()
                container.font = DS.mono(12, medium: true)
                container.foregroundColor = Theme.accent
                container.backgroundColor = Theme.accent.opacity(0.18)
                container.underlineStyle = Text.LineStyle(pattern: .solid, color: .clear)
                if let url = URL(string: "rozmova-cite://\(number)") {
                    container.link = url
                }
                result += AttributedString(" \(number) ", attributes: container)
            }
        }
        return result
    }

    private static func numbered(_ trimmed: String) -> (String, String)? {
        guard let dot = trimmed.firstIndex(of: ".") else { return nil }
        let label = trimmed[..<dot]
        guard !label.isEmpty, label.allSatisfy(\.isNumber), label.count <= 3 else { return nil }
        let rest = trimmed[trimmed.index(after: dot)...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }
        return (String(label), rest)
    }
}
