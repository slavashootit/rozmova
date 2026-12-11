import AppKit
import AVFoundation
import SwiftUI

/// Offscreen PNGs of the calls window, for design review.
/// Invented calls only. The process must be started with `ROZMOVA_HOME` pointed at an empty
/// folder so nothing here can stat the author's History. Keychain is not consulted:
/// `AIProvider.previewReady` answers the privacy line.
@MainActor
public enum DesignShots {
    /// The invented library as files on disk, for a test copy of the app run with `ROZMOVA_HOME`.
    public static func writeDemo() throws {
        guard let home = ProcessInfo.processInfo.environment["ROZMOVA_HOME"],
              !home.contains("/Library/Application Support") else {
            throw ShotError("Refusing to write demo data without an isolated ROZMOVA_HOME")
        }
        let fixture = Fixture.make(english: false)
        for call in fixture.calls {
            try call.meta.save(to: call.layout)
            try SegmentsFile.save(call.pieces, to: call.layout)
        }
        let people = Prefs.appFolder.appendingPathComponent("People", isDirectory: true)
        try FileManager.default.createDirectory(at: people, withIntermediateDirectories: true)
        try JSONEncoder().encode(fixture.people).write(to: people.appendingPathComponent("people.json"))
    }

    public static func writeAll(to folder: URL, matching: String? = nil) throws -> Int {
        let home = ProcessInfo.processInfo.environment["ROZMOVA_HOME"] ?? ""
        if home.isEmpty || home.contains("/Library/Application Support") {
            throw ShotError("Refusing to snapshot without an isolated ROZMOVA_HOME")
        }
        AIProvider.previewCurrent = .anthropic
        AIProvider.previewReady = true
        DS.registerFonts(from: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/Fonts").standardizedFileURL)
        defer {
            AIProvider.previewCurrent = nil
            AIProvider.previewReady = nil
            L10n.previewLanguage = nil
        }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written = 0
        for spec in specs where matching == nil || spec.file.contains(matching!) {
            L10n.previewLanguage = spec.english ? .en : .uk
            let size = spec.size
            let view = scene(spec)
                .environment(\.locale, L10n.locale)
                .environment(\.colorScheme, spec.dark ? .dark : .light)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
            let data = try rasterize(view, size: size, dark: spec.dark)
            try data.write(to: folder.appendingPathComponent(spec.file))
            written += 1
            print("\(spec.file)  \(data.count)")
        }
        return written
    }

    struct Spec {
        var scene: String
        var english: Bool
        var dark: Bool
        var size: CGSize

        var file: String {
            let lang = english ? "en" : "uk"
            let scheme = dark ? "dark" : "light"
            return "\(scene)-\(lang)-\(scheme)-\(Int(size.width))x\(Int(size.height)).png"
        }
    }

    /// Every screen at the prototype's size, the call page also at the window's minimum.
    private static var specs: [Spec] {
        let wide = CGSize(width: 1360, height: 900)
        let pages = ["overview", "call", "analysis", "stats", "participants", "calendar", "people", "ask", "answer"]
        var all = pages.map { Spec(scene: $0, english: false, dark: true, size: wide) }
        all.append(Spec(scene: "call", english: false, dark: true, size: CGSize(width: 960, height: 600)))
        all.append(Spec(scene: "overview", english: false, dark: true, size: CGSize(width: 960, height: 600)))
        all.append(Spec(scene: "overview", english: false, dark: true, size: CGSize(width: 1200, height: 800)))
        // A month of daily bars: the case that once pushed the page past a 1200-wide window.
        all.append(Spec(scene: "overview-weeks", english: false, dark: true, size: CGSize(width: 1200, height: 800)))
        // English twins of the pages the site shows on /en/.
        for page in pages {
            all.append(Spec(scene: page, english: true, dark: true, size: wide))
        }
        all.append(Spec(scene: "guest", english: false, dark: true, size: wide))
        all.append(Spec(scene: "reminders", english: false, dark: true, size: CGSize(width: 520, height: 460)))
        let settings = CGSize(width: 720, height: 520)
        for section in SettingsSection.allCases {
            all.append(Spec(scene: "settings-\(section.rawValue)", english: false, dark: true, size: settings))
        }
        all.append(Spec(scene: "settings-report", english: true, dark: true, size: settings))
        all.append(Spec(scene: "wizard", english: false, dark: true, size: CGSize(width: 520, height: 420)))
        all.append(Spec(scene: "wizard-test", english: false, dark: true, size: CGSize(width: 520, height: 420)))
        return all
    }

    private static func scene(_ spec: Spec) -> AnyView {
        let fixture = Fixture.make(english: spec.english)
        let library = CallLibrary()
        let player = PlayerModel()
        switch spec.scene {
        case "answer":
            library.installDesignPreview(calls: fixture.calls, selection: CallLibrary.askID)
            library.installDesignAsk(question: fixture.question, answer: fixture.answer)
            return AnyView(cabinetWindow(library: library, player: player)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "call", "analysis", "stats", "participants":
            library.installDesignPreview(calls: fixture.calls, selection: fixture.calls[0].id)
            player.tab = ["analysis": CabinetTab.analysis, "stats": .stats, "participants": .people][spec.scene] ?? .transcript
            return AnyView(cabinetWindow(library: library, player: player)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "guest":
            library.installDesignPreview(calls: fixture.calls, selection: fixture.calls[1].id)
            library.installDesignPeople(fixture.people)
            player.tab = .people
            return AnyView(cabinetWindow(library: library, player: player)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "overview-weeks":
            library.installDesignPreview(calls: fixture.calls + Fixture.earlierWeeks(), selection: CallLibrary.overviewID)
            library.installDesignPeople(fixture.people)
            return AnyView(cabinetWindow(library: library, player: player)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "overview", "calendar", "people", "ask":
            let page = ["overview": CallLibrary.overviewID, "calendar": CallLibrary.calendarID,
                        "people": CallLibrary.peopleID, "ask": CallLibrary.askID][spec.scene] ?? CallLibrary.overviewID
            library.installDesignPreview(calls: fixture.calls, selection: page)
            library.installDesignPeople(fixture.people)
            return AnyView(cabinetWindow(library: library, player: player)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "reminders":
            library.installDesignPreview(calls: fixture.calls, selection: fixture.calls[0].id)
            library.installDesignReminders(tasks: fixture.tasks)
            return AnyView(remindersSheet(library: library, call: fixture.calls[0])
                .background(Color(nsColor: .windowBackgroundColor)))
        case let scene where scene.hasPrefix("settings-"):
            // No reload(): the harness must not read Prefs of the author or the Keychain.
            let model = SettingsModel()
            model.section = SettingsSection(rawValue: String(scene.dropFirst("settings-".count))) ?? .general
            model.folderPath = "~/Movies/Rozmova"
            model.technicalUsage = tr("1,2 ГБ, дзвінків: 14", "1.2 GB, calls: 14")
            model.savedKeys = [Keychain.claudeKey]
            return AnyView(SettingsView(model: model).background(DS.background))
        case "wizard":
            let model = FirstRunModel()
            model.step = .welcome
            return AnyView(wizardScreen(model))
        case "wizard-test":
            let model = FirstRunModel()
            model.step = .test
            model.micLevel = 0.72
            model.systemLevel = 0.04
            model.status = tr(
                "Мікрофон ок, а системний звук тихий. Увімкни будь-який звук на Маці і натисни перевірку знову.",
                "Microphone OK, but system audio is silent. Play any sound on the Mac and run the check again."
            )
            return AnyView(wizardScreen(model))
        default:
            return AnyView(Color.clear)
        }
    }

    /// `ImageRenderer` draws `NavigationSplitView` as an empty prohibition mark.
    /// An offscreen window (never key, never on a visible display) renders the real AppKit chrome.
    private static var applicationReady = false

    private static func rasterize<V: View>(_ view: V, size: CGSize, dark: Bool) throws -> Data {
        if !applicationReady {
            NSApplication.shared.setActivationPolicy(.accessory)
            applicationReady = true
        }
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        for _ in 0..<10 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.04))
            hosting.layoutSubtreeIfNeeded()
        }
        hosting.wantsLayer = true
        let scale: CGFloat = 2
        let pixelsWide = Int(size.width * scale)
        let pixelsHigh = Int(size.height * scale)
        guard let ctx = CGContext(
            data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw ShotError("Could not allocate bitmap") }
        ctx.translateBy(x: 0, y: CGFloat(pixelsHigh))
        ctx.scaleBy(x: scale, y: -scale)
        hosting.layer?.render(in: ctx)
        window.orderOut(nil)
        window.contentView = nil
        guard let cg = ctx.makeImage() else { throw ShotError("Layer render returned nil") }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw ShotError("Could not encode PNG")
        }
        if png.count < 5000 {
            throw ShotError("PNG looks empty (\(png.count) bytes)")
        }
        return png
    }

    struct ShotError: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }
}

// MARK: - Invented library

private enum Fixture {
    struct Built {
        var calls: [CallRecord]
        var question: String
        var answer: AskCalls.Answer
        var tasks: [CallTaskDraft]
        var people: [Person] = []
    }

    @MainActor static func make(english: Bool) -> Built {
        let zone = TimeZone(identifier: "Europe/Kyiv") ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func day(_ d: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(timeZone: zone, year: 2026, month: 12, day: d, hour: hour, minute: minute))!
        }

        let media = writeMedia(ids: ["Design_Plan", "Design_Demo", "Design_Sync"])
        let plan = call(
            id: "Design_Plan",
            app: "Chrome",
            title: english ? "Meet: quarter-plan" : "Meet: plan-kvartalu",
            eventTitle: english ? "Quarter plan" : "План кварталу",
            calendarName: english ? "Work" : "Робота",
            started: day(8, 10, 0),
            duration: 48 * 60,
            names: [
                "Співрозмовник 1": english ? "Olena Koval" : "Олена Коваль",
                "Співрозмовник 2": english ? "Marko Shevchenko" : "Марко Шевченко",
            ],
            attendees: english ? ["Olena Koval", "Marko Shevchenko"] : ["Олена Коваль", "Марко Шевченко"],
            bookmarks: [40, 48, 55, 70, 200, 380, 390, 610, 900, 912, 1288, 1305, 1400, 1410, 1600],
            pieces: planPieces(english: english),
            media: media["Design_Plan"]
        )
        writeExtras(plan: plan, english: english, day: day)
        let demo = call(
            id: "Design_Demo",
            app: "Zoom",
            title: nil,
            eventTitle: english ? "Client demo" : "Демо для клієнта",
            calendarName: english ? "Work" : "Робота",
            started: day(9, 15, 30),
            duration: 26 * 60,
            names: ["Співрозмовник 1": english ? "Iryna Petrenko" : "Ірина Петренко"],
            suggested: ["Співрозмовник 2": english ? "Andrii Melnyk" : "Андрій Мельник"],
            attendees: english ? ["Iryna Petrenko"] : ["Ірина Петренко"],
            bookmarks: nil,
            pieces: [
                Segment(start: 30, end: 70, speaker: "Я",
                        text: english
                            ? "Let's show the path, not the settings."
                            : "Покажемо шлях, а не налаштування."),
                Segment(start: 320, end: 350, speaker: "Співрозмовник 2",
                        text: english ? "Can we see it on a phone too?" : "А на телефоні це теж можна подивитись?"),
                Segment(start: 250, end: 310, speaker: "Співрозмовник 1",
                        text: english
                            ? "I'll build the demo on three screens and take out anything that asks about price. They need to see the path, not the rate."
                            : "Зроблю демо на трьох екранах і приберу все, що питає про прайс. Їм зараз важливо побачити шлях, а не ціну."),
            ],
            media: media["Design_Demo"]
        )
        let sync = call(
            id: "Design_Sync",
            app: "Slack",
            title: nil,
            eventTitle: english ? "Team sync" : "Синк команди",
            calendarName: english ? "Work" : "Робота",
            started: day(7, 9, 15),
            duration: 22 * 60,
            names: ["Співрозмовник 1": english ? "Andrii Melnyk" : "Андрій Мельник"],
            attendees: english ? ["Andrii Melnyk"] : ["Андрій Мельник"],
            bookmarks: nil,
            pieces: [
                Segment(start: 125, end: 180, speaker: "Співрозмовник 1",
                        text: english
                            ? "We don't change prices until January. If the client asks for a discount, we say the rate card opens after the holidays."
                            : "Ціни до січня не змінюємо. Якщо клієнт спитає про знижку, кажемо, що прайс відкриємо після свят."),
            ],
            media: media["Design_Sync"]
        )
        let calls = [plan, demo, sync]
        let hits = passages(calls: calls, english: english)
        let question = english
            ? "What did we agree about the budget, the demo, and prices?"
            : "Про що домовились щодо бюджету, демо і цін?"
        let answer = AskCalls.Answer(text: answerText(hits: hits, english: english), hits: hits, fromModel: true)
        let tasks = [
            CallTaskDraft(who: english ? "Olena Koval" : "Олена Коваль",
                          what: english ? "Send the monthly budget table" : "Надіслати таблицю бюджету по місяцях",
                          due: day(12, 18, 0)),
            CallTaskDraft(who: english ? "Marko Shevchenko" : "Марко Шевченко",
                          what: english ? "Add a column for the postponed hire" : "Додати колонку про відкладений найм",
                          due: nil),
            CallTaskDraft(who: english ? "Iryna Petrenko" : "Ірина Петренко",
                          what: english ? "Assemble a three-screen demo without prices" : "Зібрати демо на три екрани без прайсу",
                          due: day(15, 12, 0)),
            CallTaskDraft(who: english ? "Andrii Melnyk" : "Андрій Мельник",
                          what: english ? "Keep prices unchanged until January" : "Не змінювати ціни до січня",
                          due: nil),
        ]
        func person(_ uk: String, _ en: String, _ call: String, _ seconds: Double) -> Person {
            Person(name: english ? en : uk,
                   samples: [VoiceSample(call: call, label: "Співрозмовник 1", print: [], seconds: seconds)])
        }
        let people = [person("Олена Коваль", "Olena Koval", plan.id, 900),
                      person("Марко Шевченко", "Marko Shevchenko", plan.id, 420),
                      person("Ірина Петренко", "Iryna Petrenko", demo.id, 300),
                      person("Андрій Мельник", "Andrii Melnyk", sync.id, 200)]
        return Built(calls: calls, question: question, answer: answer, tasks: tasks, people: people)
    }

    @MainActor private static func writeExtras(plan: CallRecord, english: Bool, day: (Int, Int, Int) -> Date) {
        guard let home = ProcessInfo.processInfo.environment["ROZMOVA_HOME"] else { return }
        let report = english
            ? "**Quarter plan** (budget and demo; Olena, Marko)\n\n**In short.** The quarter budget stays flat; the hire waits until April.\n\n**Who does what**\n- **Marko Shevchenko:** month-by-month budget table, by Friday\n- **Olena Koval:** sign off the table with finance\n\n**Open questions**\n- Do we need a fourth seat in April?"
            : "**План кварталу** (бюджет і демо; Олена, Марко)\n\n**Коротко.** Бюджет кварталу не росте, найм відкладено до квітня. Клієнту показуємо демо без прайсу.\n\n**Хто що робить**\n- **Марко Шевченко:** таблиця бюджету по місяцях, до п'ятниці\n- **Олена Коваль:** погодити таблицю з фінансами\n\n**Відкриті питання**\n- Чи потрібна четверта ставка у квітні?"
        let file = Analyst.file(plan.layout)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? report.write(to: file, atomically: true, encoding: .utf8)
        let iso = ISO8601DateFormatter()
        func event(_ title: String, _ d: Int, _ hour: Int, _ online: Bool) -> [String: Any] {
            ["title": title, "start": iso.string(from: day(d, hour, 0)), "end": iso.string(from: day(d, hour + 1, 0)),
             "calendar": english ? "Work" : "Робота", "online": online]
        }
        let events = [event(english ? "Client call" : "Дзвінок з клієнтом", 11, 17, true),
                      event(english ? "Shoot" : "Зйомка", 12, 10, false),
                      event(english ? "Weekly review" : "Щотижневий огляд", 14, 14, true)]
        let url = Prefs.appFolder.appendingPathComponent("demo-events.json")
        try? FileManager.default.createDirectory(at: Prefs.appFolder, withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: events).write(to: url)
    }

    private static func planPieces(english: Bool) -> [Segment] {
        let lines: [(Double, Double, String, String, String)] = [
            (0, 36, "Я",
             "Почнемо з бюджету. Хочу зрозуміти, чи тягнемо ще одну ставку в цьому кварталі.",
             "Let's start with the budget. I want to know if we can afford another seat this quarter."),
            (40, 95, "Співрозмовник 1",
             "Я б не чіпала фонд оплати. Три ставки закривають план, а четверту людину візьмемо після квітневого звіту, якщо виторг не просяде.",
             "I wouldn't touch the payroll. Three seats cover the plan, and we hire a fourth person after the April report if revenue doesn't dip."),
            (100, 160, "Співрозмовник 2",
             "Зрозумів. Тоді я не ставлю вакансію в план найму, поки Олена не скаже інакше.",
             "Understood. I won't put the role on the hiring plan until Olena says otherwise."),
            (200, 250, "Я",
             "Добре. Зафіксуймо: найм відкладено, бюджет кварталу не росте.",
             "Good. Let's lock it: hiring is postponed, the quarter budget doesn't grow."),
            (380, 450, "Співрозмовник 2",
             "Добре, я зведу таблицю сам і надішлю Олені до п'ятниці, з колонкою «якщо відкласти найм».",
             "Alright, I'll build the table myself and send it to Olena by Friday, with a column for postponing the hire."),
            (610, 680, "Співрозмовник 1",
             "Без цієї таблиці фінанси не встигнуть погодити план до кінця тижня.",
             "Without that table, finance won't sign off the plan before the end of the week."),
            (900, 960, "Я",
             "Тоді в п'ятницю дивимось таблицю і більше до бюджету не повертаємось.",
             "Then on Friday we look at the table and we don't reopen the budget."),
            (1288, 1360, "Співрозмовник 1",
             "І ще про демо: клієнту не показуємо прайс, лише три екрани шляху.",
             "And about the demo: we don't show the client a rate card, only the three screens of the path."),
            (1600, 1680, "Я",
             "Прийнято. Ціни на дзвінку з клієнтом не називаємо.",
             "Agreed. We don't name prices on the client call."),
        ]
        return lines.map { start, end, speaker, uk, en in
            Segment(start: start, end: end, speaker: speaker, text: english ? en : uk)
        }
    }

    private static func passages(calls: [CallRecord], english: Bool) -> [AskCalls.Hit] {
        let plan = calls[0]
        let demo = calls[1]
        let sync = calls[2]
        func hit(_ call: CallRecord, start: Double, speaker: String, text: String, score: Double, report: Bool = false) -> AskCalls.Hit {
            AskCalls.Hit(callID: call.id, callTitle: call.title, start: start, speaker: speaker,
                         text: text, score: score, isReport: report)
        }
        let olena = plan.name(of: "Співрозмовник 1")
        let marko = plan.name(of: "Співрозмовник 2")
        let iryna = demo.name(of: "Співрозмовник 1")
        let andrii = sync.name(of: "Співрозмовник 1")
        let reportSpeaker = tr("Звіт", "Report")
        if english {
            return [
                hit(plan, start: 0, speaker: reportSpeaker, text: "The quarter budget stays flat. Three seats remain, and the marketer hire waits until April. The client demo is three screens, with no rate card.", score: 9, report: true),
                hit(plan, start: 40, speaker: olena, text: "I wouldn't touch the payroll. Three seats cover the plan, and we hire a fourth person after the April report if revenue doesn't dip.", score: 8),
                hit(plan, start: 70, speaker: olena, text: "And the month-by-month table has to exist by Friday, or finance won't have time to sign off.", score: 7.5),
                hit(plan, start: 380, speaker: marko, text: "I'll build the table myself and send it to Olena by Friday, with a column for postponing the hire.", score: 7),
                hit(demo, start: 0, speaker: reportSpeaker, text: "The client asked for a shorter first run: three screens, no settings, using a sample of their own data.", score: 6, report: true),
                hit(demo, start: 250, speaker: iryna, text: "I'll build the demo on three screens and take out anything that asks about price. They need to see the path, not the rate.", score: 5),
                hit(sync, start: 125, speaker: andrii, text: "We don't change prices until January. If the client asks for a discount, we say the rate card opens after the holidays.", score: 4),
            ]
        }
        return [
            hit(plan, start: 0, speaker: reportSpeaker, text: "Домовились не збільшувати бюджет кварталу. Три ставки лишаються, найм маркетолога відкладено до квітня. Клієнту показуємо демо на трьох екранах, без прайсу.", score: 9, report: true),
            hit(plan, start: 40, speaker: olena, text: "Я б не чіпала фонд оплати. Три ставки закривають план, а четверту людину візьмемо після квітневого звіту, якщо виторг не просяде.", score: 8),
            hit(plan, start: 70, speaker: olena, text: "І ще: таблицю з розбивкою по місяцях треба мати до п'ятниці, інакше фінанси не встигнуть погодити.", score: 7.5),
            hit(plan, start: 380, speaker: marko, text: "Добре, я зведу таблицю сам і надішлю Олені до п'ятниці, з колонкою «якщо відкласти найм».", score: 7),
            hit(demo, start: 0, speaker: reportSpeaker, text: "Клієнт просив коротший перший запуск: три екрани, без налаштувань, з прикладом їхніх даних.", score: 6, report: true),
            hit(demo, start: 250, speaker: iryna, text: "Зроблю демо на трьох екранах і приберу все, що питає про прайс. Їм зараз важливо побачити шлях, а не ціну.", score: 5),
            hit(sync, start: 125, speaker: andrii, text: "Ціни до січня не змінюємо. Якщо клієнт спитає про знижку, кажемо, що прайс відкриємо після свят.", score: 4),
        ]
    }

    /// The shape the model writes today: the call name repeated after every claim.
    private static func answerText(hits: [AskCalls.Hit], english: Bool) -> String {
        func src(_ index: Int) -> String { hits[index].source }
        if english {
            return """
            The quarter budget stays flat [\(src(0))]. Olena suggested keeping three seats and postponing the hire until April [\(src(1))]. Marko will send the month-by-month table by Friday [\(src(3))].

            ## Agreements

            1. Three seats stay, the marketer hire waits [\(src(1))].
            2. The budget table is due Friday, with a column for the postponed hire [\(src(3))].
            3. The client demo is three screens, with no rate card [\(src(5))].

            ### Prices

            Prices don't change until January, and we don't promise a discount [\(src(6))]. The client asked for a shorter first run [\(src(4))].

            Olena also said finance can't sign off without that table [\(src(2))].
            """
        }
        return """
        Бюджет кварталу вирішили не збільшувати [\(src(0))]. Олена запропонувала лишити три ставки й відкласти найм до квітня [\(src(1))]. Таблицю з розбивкою по місяцях Марко бере на себе до п'ятниці [\(src(3))].

        ## Домовленості

        1. Три ставки лишаються, найм маркетолога відкладено [\(src(1))].
        2. Таблиця бюджету — до п'ятниці, з колонкою про відкладений найм [\(src(3))].
        3. Демо для клієнта — три екрани, без прайсу [\(src(5))].

        ### Ціни

        До січня ціни не змінюються, знижку не обіцяємо [\(src(6))]. Клієнт просив коротший перший запуск [\(src(4))].

        Олена окремо нагадала, що без таблиці фінанси не встигнуть погодити план [\(src(2))].
        """
    }

    /// Short calls over the four weeks before the main fixture, for the daily chart at its widest.
    static func earlierWeeks() -> [CallRecord] {
        let zone = TimeZone(identifier: "Europe/Kyiv") ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: Date())
        return [27, 24, 22, 19, 17, 15, 12, 10, 6, 5].enumerated().map { index, back in
            let started = calendar.date(byAdding: .day, value: -back, to: today)!.addingTimeInterval(11 * 3600)
            return call(id: "Design_Earlier_\(index)", app: index % 2 == 0 ? "Zoom" : "Telegram", title: nil,
                        eventTitle: "Дзвінок \(index + 1)", calendarName: "Робота", started: started,
                        duration: Double(12 + index * 4) * 60, names: [:], attendees: [], bookmarks: nil,
                        pieces: [], media: nil)
        }
    }

    private static func call(
        id: String,
        app: String,
        title: String?,
        eventTitle: String,
        calendarName: String,
        started: Date,
        duration: Double,
        names: [String: String],
        suggested: [String: String]? = nil,
        attendees: [String],
        bookmarks: [Double]?,
        pieces: [Segment],
        media: String?
    ) -> CallRecord {
        let meta = SessionMeta(
            app: app,
            title: title,
            started: started,
            duration: duration,
            language: "uk",
            hasScreen: false,
            mediaFolder: media,
            speakerNames: names,
            event: EventLink(title: eventTitle, start: started, end: started.addingTimeInterval(duration),
                             calendar: calendarName, attendees: attendees),
            suggested: suggested,
            bookmarks: bookmarks
        )
        return CallRecord(id: id, meta: meta, pieces: pieces)
    }

    /// A one-second silent file so the call page shows the player instead of the "missing recording" line.
    private static func writeMedia(ids: [String]) -> [String: String] {
        guard let home = ProcessInfo.processInfo.environment["ROZMOVA_HOME"] else { return [:] }
        let root = URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("DesignMedia", isDirectory: true)
        var folders: [String: String] = [:]
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
        for id in ids {
            let folder = root.appendingPathComponent(id, isDirectory: true)
            let file = folder.appendingPathComponent("\(id).m4a")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: file.path) {
                    let audio = try AVAudioFile(forWriting: file, settings: settings)
                    // Two minutes of silence, so the transport has something to move through.
                    if let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 44_100) {
                        buffer.frameLength = 44_100
                        for _ in 0..<120 { try audio.write(from: buffer) }
                    }
                }
                folders[id] = folder.path
            } catch {
                continue
            }
        }
        return folders
    }
}
