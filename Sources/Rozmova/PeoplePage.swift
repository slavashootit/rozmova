import AppKit
import SwiftUI

/// Everyone Rozmova knows by voice: a card each, and a nudge about a voice still without a name.
struct PeoplePage: View {
    @ObservedObject var library: CallLibrary
    @ObservedObject var player: PlayerModel

    private struct Nameless {
        let call: CallRecord
        let speaker: String
        let guess: String?
    }

    /// Voices without a name, the ones with a suggestion first, newest calls first.
    private var nameless: [Nameless] {
        let all = library.calls.filter { !$0.isShort }.flatMap { call in
            call.speakers
                .filter { $0 != Transcriber.me && DS.isUnnamed(call.meta.speakerNames?[$0] ?? "") }
                .map { Nameless(call: call, speaker: $0, guess: call.meta.suggested?[$0]) }
        }
        return all.filter { $0.guess != nil } + all.filter { $0.guess == nil }
    }

    var body: some View {
        let others = library.people.filter { $0.name != Transcriber.me }
            .sorted { $0.samples.count == $1.samples.count ? $0.name < $1.name : $0.samples.count > $1.samples.count }
        let waiting = nameless
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageTitle(title: tr("Люди", "People"),
                          note: tr("Голоси, які ти назвав або підтвердив. За ними Rozmova підписує учасників у нових дзвінках.",
                                   "Voices you named or confirmed. Rozmova uses them to name participants in new calls."))
                if let first = waiting.first {
                    banner(first, count: waiting.count)
                }
                if others.isEmpty {
                    ContentUnavailableView(tr("Ще нікого", "Nobody yet"), systemImage: "person.2",
                                           description: Text(tr("Назви співрозмовника у вкладці «Учасники» будь-якого дзвінка.",
                                                          "Name a speaker on the “Participants” tab of any call.")))
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(others, id: \.name) { card($0, others: others) }
                }
                if let me = library.people.first(where: { $0.name == Transcriber.me }) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(tr("Мій голос", "My voice")).font(DS.title(15))
                            Text(tr("\(me.samples.count) зап.", plural(me.samples.count, "sample"))).font(DS.mono()).foregroundStyle(DS.tertiary)
                        }
                        Text(tr("Зразки з дзвінків у навушниках. За ними Rozmova відрізняє тебе від людей, які сидять поруч і говорять у той самий мікрофон.",
                                "Samples from calls on headphones. Rozmova uses them to tell you apart from people nearby speaking into the same microphone."))
                            .font(DS.font(13)).foregroundStyle(DS.secondary)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
        }
    }

    // MARK: Banner

    private func banner(_ voice: Nameless, count: Int) -> some View {
        let label = Labels.speaker(voice.speaker)
        let text = voice.guess.map {
            tr("«\(label)» у дзвінку «\(voice.call.title)» схожий на «\($0)».",
               "“\(label)” in “\(voice.call.title)” sounds like “\($0)”.")
        } ?? tr("«\(label)» у дзвінку «\(voice.call.title)» ще без імені.",
                "“\(label)” in “\(voice.call.title)” has no name yet.")
        let words = VStack(alignment: .leading, spacing: 4) {
            Text(tr(count == 1 ? "1 голос чекає на ім'я" : "Голосів без імені: \(count)",
                    plural(count, "voice") + " without a name"))
                .font(DS.font(14, .semibold))
            Text(text).font(DS.font(13)).foregroundStyle(DS.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        let buttons = HStack(spacing: 8) {
            if let url = media(of: voice.call), let start = longest(voice.speaker, in: voice.call) {
                Button { play(url, from: start) } label: { Label(tr("Послухати", "Listen"), systemImage: "play.fill") }
                    .buttonStyle(.ds)
            }
            if let guess = voice.guess {
                Button(tr("Так, це \(guess)", "Yes, it's \(guess)")) { library.confirm(voice.speaker, in: voice.call.id) }
                    .buttonStyle(.dsPrimary)
            }
            Button(voice.guess == nil ? tr("Назвати…", "Name…") : tr("Хтось інший", "Someone else")) {
                player.tab = .people
                library.selection = voice.call.id
            }
            .buttonStyle(.ds)
        }
        .fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                words.frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
                buttons
            }
            VStack(alignment: .leading, spacing: 12) {
                words
                buttons
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(fill: DS.warning.opacity(0.06), border: DS.warning.opacity(0.35))
    }

    // MARK: Card

    private func card(_ person: Person, others: [Person]) -> some View {
        let together = library.calls(with: person.name)
        let color = DS.color(forPerson: person.name)
        let open = library.openSamples.contains(person.name)
        let share = share(of: person.name, in: together)
        let sample = sampleToPlay(person)
        let count = together.isEmpty ? tr("\(person.samples.count) зап. голосу", plural(person.samples.count, "voice sample"))
            : "\(Format.calls(together.count)) · \(Format.minutes(together.reduce(0) { $0 + $1.meta.duration }))"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Avatar(name: person.name, color: color, size: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name).font(DS.title(16)).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Text(count).font(DS.mono()).foregroundStyle(DS.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let sample {
                    Button { play(sample.url, from: sample.start) } label: {
                        Image(systemName: "play.fill")
                            .foregroundStyle(DS.accent)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().strokeBorder(DS.borderStrong))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("Послухати кілька секунд цього голосу", "Play a few seconds of this voice"))
                    .accessibilityLabel(tr("Послухати \(person.name)", "Play \(person.name)"))
                }
            }
            Text(together.first.map { tr("Останній: ", "Last: ") + "\(Format.dayMonth($0.meta.started)), «\($0.title)»" }
                    ?? tr("Дзвінків з іменем ще немає", "No calls with this name yet"))
                .font(DS.font(13))
                .lineLimit(1)
            if let share {
                HStack(spacing: 10) {
                    GeometryReader { box in
                        ZStack(alignment: .leading) {
                            Capsule().fill(DS.active)
                            Capsule().fill(color).frame(width: max(6, box.size.width * CGFloat(share)))
                        }
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                    Text(tr("говорить \(Int((share * 100).rounded()))% часу", "talks \(Int((share * 100).rounded()))% of the time"))
                        .font(DS.mono()).foregroundStyle(DS.secondary).fixedSize()
                }
            }
            Label(tr("Голос підтверджено", "Voice confirmed"), systemImage: "checkmark")
                .font(DS.font(12))
                .foregroundStyle(DS.accent)
                .padding(.horizontal, 10)
                .frame(minHeight: 24)
                .background(Capsule().fill(DS.accent.opacity(0.14)))
            HStack(spacing: 8) {
                Spacer()
                if others.count > 1 {
                    Menu {
                        Section(tr("Це та сама людина, що й…", "Same person as…")) {
                            ForEach(others.filter { $0.name != person.name }, id: \.name) { other in
                                Button(other.name) { library.renamePerson(person.name, to: other.name) }
                            }
                        }
                    } label: {
                        MenuFace { Image(systemName: "person.2") }
                    }
                    .dsMenu()
                    .help(tr("Об'єднати з іншою людиною", "Merge with another person"))
                    .accessibilityLabel(tr("Це та сама людина, що й…", "Same Person As…"))
                }
                Button(tr("Перейменувати", "Rename")) { askName(for: person) }.buttonStyle(.ds)
                Button(tr("Дзвінки", "Calls")) {
                    if open { library.openSamples.remove(person.name) } else { library.openSamples.insert(person.name) }
                }
                .buttonStyle(.ds)
                .accessibilityAddTraits(open ? .isSelected : [])
            }
            if open { details(person, together: together) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// The calls with this person and the recordings that taught their voice.
    private func details(_ person: Person, together: [CallRecord]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(DS.border).frame(height: 1)
            ForEach(together) { call in
                Button { library.selection = call.id } label: {
                    HStack {
                        Text(call.title).font(DS.font(13)).lineLimit(1)
                        Spacer()
                        Text(Format.dayMonth(call.meta.started)).font(DS.mono()).foregroundStyle(DS.secondary)
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(tr("Зразки голосу", "Voice samples")).font(DS.font(12, .semibold)).foregroundStyle(DS.tertiary).padding(.top, 6)
            ForEach(person.samples.sorted { $0.call > $1.call }, id: \.key) { sample in
                let call = library.calls.first { $0.id == sample.call }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(call?.title ?? tr("Дзвінок видалено", "Call deleted")).font(DS.font(13)).lineLimit(1)
                        Text(tr("говорив(ла) ", "spoke ") + Format.minutes(sample.seconds))
                            .font(DS.mono()).foregroundStyle(DS.secondary)
                    }
                    Spacer()
                    Button { library.removeSample(sample) } label: {
                        Image(systemName: "trash").frame(width: 36, height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.secondary)
                    .help(tr("Не вчитися на цьому записі: якщо тут підписано не ту людину", "Don't learn from this sample (wrong person named)"))
                    .accessibilityLabel(tr("Не вчитися на цьому записі", "Don't learn from this sample"))
                }
                .frame(minHeight: 40)
            }
        }
    }

    // MARK: Data

    private func share(of name: String, in calls: [CallRecord]) -> Double? {
        var mine = 0.0
        var all = 0.0
        for call in calls {
            for piece in call.pieces {
                let seconds = max(piece.end - piece.start, 0)
                all += seconds
                if call.meta.speakerNames?[piece.speaker] == name { mine += seconds }
            }
        }
        return all > 0 ? mine / all : nil
    }

    private func media(of call: CallRecord) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: call.layout.video.path) { return call.layout.video }
        return fm.fileExists(atPath: call.layout.audio.path) ? call.layout.audio : nil
    }

    /// Where this voice speaks longest in the call.
    private func longest(_ speaker: String, in call: CallRecord) -> Double? {
        call.turns.filter { $0.speaker == speaker }.max { ($0.end - $0.start) < ($1.end - $1.start) }?.start
    }

    private func sampleToPlay(_ person: Person) -> (url: URL, start: Double)? {
        for sample in person.samples.sorted(by: { $0.call > $1.call }) {
            guard let call = library.calls.first(where: { $0.id == sample.call }),
                  let url = media(of: call), let start = longest(sample.label, in: call) else { continue }
            return (url, start)
        }
        return nil
    }

    private func play(_ url: URL, from start: Double) {
        player.load(url)
        player.sample(from: start)
    }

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
}
