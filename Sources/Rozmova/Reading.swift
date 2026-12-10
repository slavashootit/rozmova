import AppKit
import SwiftUI

/// "Ask your calls" on the wide side: a reading column, not a sidebar note.
struct AskPage: View {
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    field
                    Text(AskCalls.privacyLine(provider: AIProvider.current))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !library.askedQuestion.isEmpty || library.askAnswer != nil || library.askBusy {
                        tools
                    }
                    if !library.askedQuestion.isEmpty {
                        Text(library.askedQuestion)
                            .font(.title.weight(.semibold))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if library.askBusy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(tr("Шукаю в дзвінках…", "Searching your calls…"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let answer = library.askAnswer {
                        answerBody(answer)
                    } else if !library.askBusy && library.askedQuestion.isEmpty {
                        Text(tr("Шукаю в розшифровках і звітах на цьому Маці.",
                                "Searches transcripts and reports on this Mac."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 660, alignment: .leading)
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
        HStack(spacing: 10) {
            Image(systemName: "sparkle.magnifyingglass")
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            TextField(placeholder, text: $library.askQuery)
                .textFieldStyle(.plain)
                .font(.title3)
                .onSubmit { library.askCalls() }
                .accessibilityLabel(tr("Питання до дзвінків", "Question for your calls"))
            if library.askBusy {
                ProgressView().controlSize(.small)
            } else {
                Button(tr("Спитати", "Ask")) { library.askCalls() }
                    .buttonStyle(.borderedProminent)
                    .disabled(library.askQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .disabled(library.askBusy)
    }

    private var tools: some View {
        HStack(spacing: 12) {
            Button { library.leaveAskPage() } label: {
                Label(tr("Назад", "Back"), systemImage: "chevron.left")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            Spacer()
            if let text = library.askAnswer?.text, !text.isEmpty {
                Button {
                    let plain = AnswerCite.normalized(text, hits: library.askAnswer?.hits ?? [])
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(plain, forType: .string)
                } label: {
                    Label(tr("Скопіювати відповідь", "Copy answer"), systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private func answerBody(_ answer: AskCalls.Answer) -> some View {
        if !answer.text.isEmpty {
            ReadingBlocks(text: answer.text, hits: answer.hits)
                .textSelection(.enabled)
                .foregroundStyle(answer.fromModel ? Color.primary : Color.orange)
        }
        if answer.hits.isEmpty {
            Text(tr("Нічого схожого в дзвінках не знайшлося. Спробуй інші слова.",
                    "Nothing similar turned up in your calls. Try other words."))
                .foregroundStyle(.secondary)
        } else {
            Text(tr("Звідки це", "Sources"))
                .font(.title3.weight(.semibold))
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            let groups = AskSources.groups(hits: answer.hits) { id in
                library.calls.first { $0.id == id }.map { Format.shortDay($0.meta.started) } ?? ""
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
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(group.date)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(group.passages) { passage in
                Button { open(passage.hit) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(passage.number)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Theme.accent.opacity(0.16)))
                        VStack(alignment: .leading, spacing: 3) {
                            if passage.hit.isReport {
                                Text(tr("Звіт", "Report"))
                                    .font(.subheadline.weight(.medium))
                            } else {
                                HStack(spacing: 8) {
                                    Text(when(passage.hit))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(passage.hit.speaker)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                }
                            }
                            Text(passage.hit.text)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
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
        .modifier(Surface(radius: 14))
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
                .font(level == 1 ? .title2.weight(.semibold) : level == 2 ? .title3.weight(.semibold) : .headline)
                .padding(.top, isFirst ? 0 : level == 3 ? 14 : 20)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
        case .bullet(let body):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("•")
                    .foregroundStyle(.secondary)
                    .frame(width: 16, alignment: .trailing)
                Text(attributed(body))
                    .font(.title3)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 6)
        case .number(let label, let body):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22, alignment: .trailing)
                Text(attributed(body))
                    .font(.title3)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 8)
        case .paragraph(let body):
            Text(attributed(body))
                .font(.title3)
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
                container.font = .caption.weight(.semibold)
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
