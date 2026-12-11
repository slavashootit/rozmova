import AppKit
import Combine
import AVFoundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let detector = CallDetector()
    private let notifier = Notifier()
    private let prompt = CallPrompt()
    private var session: RecordingSession?
    private var starting = false
    /// Session whose `start()` is still running (folder already exists).
    private var startingSession: RecordingSession?
    /// The call the "record?" prompt is about.
    private var pendingCall: CallApp?
    private var tick: Timer?
    private var statusSymbol: String?
    /// Recordings are processed one at a time: speech recognition already uses the whole chip.
    private var processing: Task<Void, Never>?
    private var processingCount = 0
    private let settings = SettingsWindowController()
    private let cabinet = CabinetWindowController()
    private let firstRun = FirstRunWindowController()
    // Certificates: "Rozmova Release" (the release workflow) and "Bufer Dev" (a release built by hand).
    private let updates = Updater(.init(repo: "slavashootit/rozmova", bundleID: "com.slava.rozmova",
                                        assetSuffix: ".dmg",
                                        releaseCertificates: ["3276e17fb5835a89604ebda595df58a57cc5d524",
                                                              "818cb35a846204786d9a005e23b523e61bb96fc3"],
                                        preferredIdentity: "Kadr Dev"))
    private var updateErrorWatch: AnyCancellable?
    private var hotKey: HotKey?
    private var markHotKey: HotKey?
    private let markHUD = MarkHUD()
    /// Online meetings already announced, so each gets one reminder.
    private var remindedMeetings: Set<String> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.settleLanguageDefault()
        DS.registerFonts()
        // One dark look: alerts, the export panel and system controls follow the windows.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try? FileManager.default.createDirectory(at: Prefs.recordingsFolder, withIntermediateDirectories: true)
        setUpStatusItem()
        DockPresence.installMainMenu()

        notifier.setUp()
        notifier.onOpen = { [weak self] url in self?.open(url) }
        cabinet.library.onToggleRecording = { [weak self] in self?.toggleRecording() }
        cabinet.library.onOpenSettings = { [weak self] in self?.openSettings() }
        cabinet.library.onReprocess = { [weak self] layout in self?.enqueue(layout) }
        cabinet.library.onSaveFailure = { [weak self] message in
            self?.notifier.post(title: tr("Не збереглося", "Couldn't save"), body: message)
        }
        Migration.run()
        prompt.onRecord = { [weak self] in self?.recordPendingCall() }
        prompt.onDismiss = { [weak self] in self?.pendingCall = nil }
        prompt.onNeverAsk = { [weak self] in self?.ignoreCall(self?.pendingCall) }

        detector.onCallStarted = { [weak self] call in self?.callStarted(call) }
        detector.onCallEnded = { [weak self] call in self?.callEnded(call) }
        detector.start()

        if FirstRunModel.shouldShow {
            DispatchQueue.main.async { [weak self] in self?.firstRun.show() }
        }
        NotificationCenter.default.addObserver(forName: .rozmovaShowFirstRun, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.firstRun.show() }
        }

        // Old technical files: now, then every 6 hours while the app sits in the menu bar.
        let days = Prefs.cleanupDays
        Task.detached(priority: .background) { Cleanup.run(olderThanDays: days) }
        let cleanupTimer = Timer(timeInterval: 6 * 3600, repeats: true) { _ in
            let days = Prefs.cleanupDays
            Task.detached(priority: .background) { Cleanup.run(olderThanDays: days) }
        }
        RunLoop.main.add(cleanupTimer, forMode: .common)

        if Prefs.engine == .parakeet {
            Task.detached(priority: .background) { await Parakeet.prefetch() }
        }

        // `open -a Rozmova --args --process Call_2026-12-01_11-02`: transcribe a call again
        // (and write its report) without the dashboard, for testing.
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--process"), index + 1 < args.count {
            let name = args[index + 1]
            if let meta = try? SessionMeta.load(from: Layout(name: name, mediaFolder: Prefs.recordingsFolder)) {
                let media = meta.mediaFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
                    ?? Prefs.recordingsFolder.appendingPathComponent(name, isDirectory: true)
                let layout = Layout(name: name, mediaFolder: media)
                if layout.hasTracks { enqueue(layout) }
            }
        }

        applyHotKey()
        NotificationCenter.default.addObserver(forName: .rozmovaHotKeyChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyHotKey() }
        }

        NotificationCenter.default.addObserver(forName: .rozmovaLanguageChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                DockPresence.installMainMenu()
                self?.settings.relocalize()
                self?.cabinet.relocalize()
            }
        }

        // A reminder shortly before online meetings from Calendar.
        let meetingTimer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.remindMeetings() }
        }
        RunLoop.main.add(meetingTimer, forMode: .common)

        // New releases: at launch, then once a day.
        updates.onFound = { [weak self] release in
            guard Prefs.announcedVersion != release.version else { return }
            Prefs.announcedVersion = release.version
            self?.notifier.post(title: tr("Вийшла Rozmova \(release.version)", "Rozmova \(release.version) is out"),
                                body: tr("У тебе \(Updater.current). Онови в меню Rozmova: «Оновити до \(release.version)».",
                                         "You have \(Updater.current). In the Rozmova menu choose “Update to \(release.version)”."),
                                link: release.page)
        }
        updates.onInstallFailed = { [weak self] release, reason in
            self?.notifier.post(title: tr("Rozmova \(release.version) не встановилась", "Rozmova \(release.version) wasn't installed"),
                                body: reason, link: release.page)
        }
        settings.model.retryUpdateCheck = { [weak self] in
            guard let self else { return }
            Task { await self.updates.check() }
        }
        updateErrorWatch = updates.$checkError.sink { [weak self] reason in
            MainActor.assumeIsolated { self?.settings.model.updateError = reason }
        }
        if Prefs.checkUpdates { Task { await updates.check() } }
        let updateTimer = Timer(timeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Prefs.checkUpdates { Task { await self.updates.check() } }
            }
        }
        RunLoop.main.add(updateTimer, forMode: .common)

        // `open -a Rozmova --args --demo-prompt` shows the prompt without a real call.
        if CommandLine.arguments.contains("--demo-prompt") {
            pendingCall = CallApp(bundleID: "us.zoom", name: "Zoom", known: true)
            prompt.show(call: pendingCall!, title: tr("Щотижневий синк команди", "Weekly team sync"))
        }

        // A demo folder never asks for the microphone and opens its window at once.
        if Prefs.isDemo {
            cabinet.show()
            return
        }
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            if !granted {
                Log.info("Microphone access denied")
            }
        }
    }

    /// Click on the Dock icon (or Cmd+Tab) with no window in front: bring the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        if let minimized = DockPresence.openWindows.first(where: { $0.isMiniaturized }) {
            minimized.deminiaturize(nil)
        } else {
            cabinet.show()
        }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let active = session ?? startingSession
        guard active != nil || starting else { return .terminateNow }
        // Close the files properly, otherwise the last minutes of audio are lost.
        // Cap wait so a hung ScreenCaptureKit stop cannot freeze Quit forever.
        let toStop = session
        let pending = startingSession
        self.session = nil
        Task {
            // If start() is still running, give it a short window to finish or fail.
            if toStop == nil, starting {
                let deadline = Date().addingTimeInterval(8)
                while starting, Date() < deadline {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            let session = toStop ?? self.session ?? pending ?? self.startingSession
            self.session = nil
            self.startingSession = nil
            if let session {
                let stopping = Task { _ = await session.stop() }
                let finished = await Deadline.run(seconds: 8, stopping) != nil
                if !finished {
                    Log.info("session.stop timed out on quit")
                }
                // Half-made Call_… with no real audio: clean up. Never delete real recordings.
                IncompleteRecording.discardIfEmpty(session.layout)
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Runs `work` and returns false if it does not finish within `seconds`.
    // MARK: - Calls

    private func callStarted(_ call: CallApp) {
        updateStatus()
        guard session == nil, !starting else { return }
        switch Prefs.autoMode {
        case .off:
            return
        case .auto where call.known:
            startRecording(call: call)
        default:
            pendingCall = call
            prompt.show(call: call, title: CalendarEvents.shared.current()?.title ?? KnownApps.meetingTitle(for: call))
        }
    }

    private func callEnded(_ call: CallApp) {
        prompt.hide()
        pendingCall = nil
        if let session, session.autoStop {
            stopRecording()
        }
        updateStatus()
    }

    private func recordPendingCall() {
        startRecording(call: pendingCall ?? detector.current)
        pendingCall = nil
    }

    // MARK: - Recording

    /// `screen` nil follows the setting (and the prompt's checkbox, which changes it).
    private func startRecording(call: CallApp?, screen: Bool? = nil) {
        guard session == nil, !starting else { return }
        prompt.hide()
        starting = true
        updateStatus()
        let title = call.flatMap { KnownApps.meetingTitle(for: $0) }
        let newSession: RecordingSession
        do {
            // Started during a detected call: stop when that call ends. Otherwise only by hand.
            newSession = try RecordingSession(app: call?.name ?? Labels.manualApp, bundleID: call?.bundleID, title: title,
                                              screen: screen ?? Prefs.recordScreen, autoStop: call != nil)
        } catch {
            starting = false
            updateStatus()
            showError(tr("Не вдалося створити теку для запису", "Couldn't create the recording folder"), error)
            return
        }
        newSession.onSystemCaptureFailure = { [weak self] error in
            if case ProcessTapError.waitingForPermission = error {
                self?.notifier.post(title: tr("Дозволь запис системного звуку", "Allow system audio recording"),
                                    body: error.localizedDescription)
                return
            }
            if case ProcessTapError.otherSideSilent = error {
                self?.notifier.post(title: tr("Не чути співрозмовника", "Can't hear the other side"),
                                    body: error.localizedDescription)
                return
            }
            self?.notifier.post(title: tr("Звук співрозмовника більше не пишеться", "The other side's audio stopped recording"),
                                body: tr("\(error.localizedDescription) Мікрофон пишеться далі.", "\(error.localizedDescription) The microphone is still recording."))
        }
        newSession.onMicrophoneFailure = { [weak self] error in
            self?.notifier.post(title: tr("Мікрофон більше не пишеться", "The microphone stopped recording"),
                                body: tr("\(error.localizedDescription) Звук співрозмовника пишеться далі.",
                                         "\(error.localizedDescription) The other side's audio is still recording."))
        }
        startingSession = newSession
        Task {
            do {
                try await newSession.start()
                startingSession = nil
                session = newSession
                applyHotKey()
                Log.info("Recording: \(newSession.folder.path)")
            } catch {
                startingSession = nil
                IncompleteRecording.discardIfEmpty(newSession.layout)
                try? FileManager.default.removeItem(at: newSession.folder)
                let wantsScreen = screen ?? Prefs.recordScreen
                let hint: String
                if wantsScreen {
                    hint = tr("""
                        Перевір дозволи в System Settings → Privacy & Security: «Microphone» і \
                        «Screen & System Audio Recording» мають бути увімкнені для Rozmova. \
                        Після зміни дозволу перезапусти програму.
                        """, """
                        Check System Settings → Privacy & Security: “Microphone” and \
                        “Screen & System Audio Recording” must be on for Rozmova. \
                        Restart the app after changing a permission.
                        """)
                } else {
                    hint = tr("""
                        Перевір дозволи в System Settings → Privacy & Security: «Microphone» і \
                        «Запис екрана й системного звуку» → розділ лише системного звуку \
                        (System Audio Recording Only) для Rozmova. Після зміни дозволу перезапусти програму.
                        """, """
                        Check System Settings → Privacy & Security: “Microphone” and \
                        Screen & System Audio Recording → System Audio Recording Only for Rozmova. \
                        Restart the app after changing a permission.
                        """)
                }
                showError(tr("Запис не почався", "Recording didn't start"), error, hint: hint)
            }
            starting = false
            updateStatus()
        }
    }

    private func stopRecording() {
        guard let session else { return }
        self.session = nil
        applyHotKey()
        updateStatus()
        Task {
            let meta = await session.stop()
            Log.info("Stopped after \(Int(meta.duration)) s")
            Prefs.lastRecording = session.folder
            // Seconds even for an hour: no re-encoding. Done before the "saved" notice, so the
            // folder it opens already has the .m4a and the .mp4 with sound.
            var body = "\(session.folder.lastPathComponent)\n"
                + tr("Розшифровка прийде окремим сповіщенням.", "You'll get a separate notification with the transcript.")
            do {
                try await Mixdown.run(session.layout)
            } catch {
                Log.info("Mixdown failed: \(error.localizedDescription)")
                body += "\n" + tr("Спільний аудіофайл не зібрався; окремі доріжки лежать у прихованій теці .raw.",
                                  "Couldn't build the combined audio file; the separate tracks are in the hidden .raw folder.")
            }
            notifier.post(title: tr("Запис збережено", "Recording saved"), body: body, file: session.folder)
            if let micFails = meta.micWriteFailures, TrackWriteHealth.isCompromised(failureCount: micFails) {
                notifier.post(title: tr("Доріжка мікрофона пошкоджена", "Microphone track may be incomplete"),
                              body: tr("Під час запису частина звуку з мікрофона не записалась (\(micFails)). Розшифровка твоєї сторони може бути дірявою.",
                                       "Some microphone audio failed to write (\(micFails)). Your side of the transcript may have gaps."),
                              file: session.folder)
            }
            if let sysFails = meta.systemWriteFailures, TrackWriteHealth.isCompromised(failureCount: sysFails) {
                notifier.post(title: tr("Доріжка співрозмовника пошкоджена", "Other-side track may be incomplete"),
                              body: tr("Під час запису частина звуку співрозмовника не записалась (\(sysFails)). Розшифровка може бути дірявою.",
                                       "Some other-side audio failed to write (\(sysFails)). The transcript may have gaps."),
                              file: session.folder)
            }
            if let error = session.metaSaveError {
                notifier.post(title: tr("Не збереглися дані дзвінка", "Couldn't save call data"),
                              body: error.localizedDescription, file: session.folder)
            }
            enqueue(session.layout)
        }
    }

    /// A transcript (it lives in History) opens in the dashboard; anything else in Finder.
    private func open(_ url: URL) {
        if url.path.hasPrefix(Prefs.historyFolder.path) {
            cabinet.show(callID: url.deletingLastPathComponent().lastPathComponent)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func enqueue(_ layout: Layout) {
        let previous = processing
        processingCount += 1
        cabinet.library.processing = processingCount
        updateStatus()
        processing = Task {
            await previous?.value
            do {
                let result = try await Pipeline.process(layout)
                let body = [layout.name, result.note].compactMap { $0 }.joined(separator: "\n")
                notifier.post(title: tr("Розшифровка готова", "Transcript ready"), body: body, file: result.file)
                if result.note == nil, Prefs.autoAnalysis, AIProvider.current.isReady {
                    cabinet.refresh()
                    if await Analyst.shared.run(layout) != nil {
                        notifier.post(title: tr("Звіт про дзвінок готовий", "Call report ready"), body: layout.name, file: result.file)
                    } else {
                        notifier.post(title: tr("Звіт про дзвінок не вдався", "Call report failed"),
                                      body: Analyst.shared.errors[layout.name] ?? layout.name, file: result.file)
                    }
                }
            } catch {
                Log.info("Processing \(layout.name) failed: \(error.localizedDescription)")
                notifier.post(title: tr("Обробка не вдалася", "Processing failed"),
                              body: "\(layout.name): \(error.localizedDescription)", file: layout.mediaFolder)
            }
            cabinet.refresh()
            processingCount -= 1
            cabinet.library.processing = processingCount
            updateStatus()
        }
    }

    // MARK: - Shortcut, meetings

    private func applyHotKey() {
        hotKey?.unregister()
        hotKey = nil
        markHotKey?.unregister()
        markHotKey = nil
        guard Prefs.hotKey else { return }
        hotKey = HotKey.record { [weak self] in self?.toggleRecording() }
        // ⌃⌥M only while recording — do not grab it globally the rest of the time.
        if session != nil {
            markHotKey = HotKey.markMoment { [weak self] in self?.markMoment() }
        }
    }

    private func toggleRecording() {
        if session != nil {
            stopRecording()
        } else {
            recordPendingCall()
        }
    }

    private func markMoment() {
        guard let session else { return }
        let mark = session.markMoment()
        // A repeat still gets the card, so the press never feels ignored.
        markHUD.show(at: mark ?? session.lastBookmark ?? session.elapsed)
        flashMenuBar()
    }

    /// Brief flash so the menu-bar icon confirms the bookmark without a notification.
    private func flashMenuBar() {
        guard let button = statusItem?.button else { return }
        let previous = button.contentTintColor
        button.contentTintColor = .systemYellow
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak button] in
            button?.contentTintColor = previous
        }
    }

    private func remindMeetings() {
        let calendar = CalendarEvents.shared
        guard Prefs.remindMeetings, session == nil, calendar.hasAccess else { return }
        for event in calendar.onlineStarting(within: 70) where !remindedMeetings.contains(event.id) {
            remindedMeetings.insert(event.id)
            let time = DateFormatter.localizedString(from: event.start, dateStyle: .none, timeStyle: .short)
            notifier.post(title: tr("Скоро: \(event.title)", "Soon: \(Labels.eventTitle(event.title))"),
                          body: tr("Онлайн-зустріч о \(time). Клік — приєднатися; запис Rozmova запропонує, щойно почнеться дзвінок.",
                                     "Online meeting at \(time). Click to join; Rozmova will offer to record once the call starts."),
                          link: event.onlineLink)
        }
    }

    // MARK: - Status item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatus()

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatus() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
    }

    private func updateStatus() {
        if cabinet.library.recording != (session != nil) { cabinet.library.recording = session != nil }
        guard let button = statusItem?.button else { return }
        let symbol: String
        let title: String
        if let session {
            symbol = "recording"
            title = " " + Timecode.short(session.elapsed)
        } else {
            symbol = processingCount > 0 ? "processing" : "idle"
            title = ""
        }
        // Called every second: touch the menu bar only when something changed.
        // The timer gets its own white colour: with the red tint macOS drew it dark on the dark
        // recording pill, unreadable until hovered. Monospaced digits keep it from jiggling.
        if button.attributedTitle.string != title {
            button.attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: NSColor.white,
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium),
            ])
        }
        if statusSymbol != symbol {
            statusSymbol = symbol
            let image = symbol == "recording" ? StatusIcons.recording
                : symbol == "processing" ? StatusIcons.processing : StatusIcons.idle
            image.accessibilityDescription = "Rozmova"
            button.image = image
            button.imagePosition = .imageLeading
        }
        // VoiceOver: speak the same status line the menu shows as the first item.
        let spoken = statusLine()
        if button.accessibilityLabel() != spoken {
            button.setAccessibilityLabel(spoken)
        }
    }

    private func statusLine() -> String {
        if let session {
            let app = session.meta.app
            // A manual recording has no app; in English "Recording · Recording" would repeat itself.
            let name = L10n.isEnglish && app == Labels.manualApp ? "" : "\(app) · "
            return tr("Запис", "Recording") + " · \(name)\(Timecode.short(session.elapsed))"
        }
        if starting { return tr("Починаю запис…", "Starting to record…") }
        if processingCount > 0 { return tr("Обробляю записів: \(processingCount)", "Processing recordings: \(processingCount)") }
        if let call = detector.current { return tr("Дзвінок: \(call.name)", "Call: \(call.name)") }
        return tr("Чекаю на дзвінок", "Waiting for a call")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(.sectionHeader(title: tr("Розмова · запис дзвінків", "Rozmova · call recording")))
        menu.addItem(NSMenuItem(title: statusLine(), action: nil, keyEquivalent: ""))
        if let release = updates.available {
            let title: String
            switch updates.phase {
            case .installing(let text): title = text
            default: title = tr("⬆︎ Є оновлення — оновити до \(release.version)", "⬆︎ Update available: \(release.version)")
            }
            add(to: menu, title, #selector(openUpdate))
            if case .failed(let reason) = updates.phase {
                menu.addItem(NSMenuItem(title: reason, action: nil, keyEquivalent: ""))
            }
        } else if Prefs.checkUpdates, let reason = updates.checkError {
            add(to: menu, tr("⚠︎ Не вдалося перевірити оновлення. Спробувати ще", "⚠︎ Update check failed. Try again"),
                #selector(retryUpdateCheck))
            menu.addItem(NSMenuItem(title: tr("Причина: \(reason)", "Reason: \(reason)"), action: nil, keyEquivalent: ""))
        }
        if Prefs.engine == .groq, !Groq.hasKey {
            add(to: menu, tr("⚠︎ Немає ключа Groq — відкрити налаштування", "⚠︎ No Groq key. Open Settings"), #selector(openSettings))
        }
        // The shortcut is shown next to what it does; it works system-wide through HotKey.
        let record: NSMenuItem
        if session != nil {
            record = add(to: menu, tr("Зупинити запис", "Stop Recording"), #selector(stopClicked))
        } else {
            let audio = add(to: menu, tr("Записати звук", "Record Audio"), #selector(startAudioClicked))
            let screen = add(to: menu, tr("Записати звук і екран", "Record Audio and Screen"), #selector(startScreenClicked))
            record = Prefs.recordScreen ? screen : audio
        }
        if Prefs.hotKey {
            record.keyEquivalent = "r"
            record.keyEquivalentModifierMask = [.control, .option]
        }
        if session != nil {
            let mark = add(to: menu, tr("Позначити момент", "Mark this moment"), #selector(markMomentClicked))
            if Prefs.hotKey {
                mark.keyEquivalent = "m"
                mark.keyEquivalentModifierMask = [.control, .option]
            }
        }
        if let call = detector.current, session == nil {
            add(to: menu, tr("\(call.name) — не дзвінок, ігнорувати", "Ignore \(call.name): not a call"), #selector(ignoreClicked))
        }

        menu.addItem(.separator())
        if let last = Prefs.lastRecording, FileManager.default.fileExists(atPath: last.path) {
            add(to: menu, tr("Останній запис: \(last.lastPathComponent)", "Last Recording: \(last.lastPathComponent)"), #selector(openLastRecording))
        }
        let dashboard = add(to: menu, tr("Мої дзвінки", "My Calls"), #selector(openCabinet))
        dashboard.keyEquivalent = "d"
        add(to: menu, tr("Усі записи у Finder", "All Recordings in Finder"), #selector(openRecordings))
        add(to: menu, tr("Обробити запис заново…", "Reprocess a Recording…"), #selector(reprocess))

        menu.addItem(.separator())
        let settingsItem = add(to: menu, tr("Налаштування…", "Settings…"), #selector(openSettings))
        settingsItem.keyEquivalent = ","
        let quit = NSMenuItem(title: tr("Вийти", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    @discardableResult
    private func add(to menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    // MARK: - Actions

    @objc private func startAudioClicked() {
        startRecording(call: detector.current, screen: false)
    }

    @objc private func startScreenClicked() {
        startRecording(call: detector.current, screen: true)
    }

    @objc private func markMomentClicked() {
        markMoment()
    }

    @objc private func stopClicked() {
        stopRecording()
    }

    @objc private func ignoreClicked() {
        ignoreCall(detector.current)
    }

    private func ignoreCall(_ call: CallApp?) {
        guard let call else { return }
        Prefs.ignoredApps = Prefs.ignoredApps + [call.bundleID]
        prompt.hide()
        pendingCall = nil
        detector.reset()
        updateStatus()
    }

    @objc private func openLastRecording() {
        guard let folder = Prefs.lastRecording else { return }
        NSWorkspace.shared.open(folder)
    }

    @objc private func openRecordings() {
        try? FileManager.default.createDirectory(at: Prefs.recordingsFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Prefs.recordingsFolder)
    }

    /// From the menu, which closes on click: report how the new check went.
    @objc private func retryUpdateCheck() {
        Task {
            await updates.check()
            if let reason = updates.checkError {
                notifier.post(title: tr("Не вдалося перевірити оновлення", "Couldn't check for updates"),
                              body: tr("Причина: \(reason)", "Reason: \(reason)"))
            } else if updates.available == nil {
                notifier.post(title: tr("Оновлень немає", "No updates"),
                              body: tr("У тебе найновіша версія, \(Updater.current).", "You have the latest version, \(Updater.current)."))
            }
        }
    }

    @objc private func openUpdate() {
        // A recording or its processing would be cut by the relaunch: wait until they are done.
        if session != nil || starting || processingCount > 0 {
            notifier.post(title: tr("Оновлення трохи почекає", "The update will wait"),
                          body: tr("Rozmova зараз пише або обробляє запис. Онови, коли закінчить.",
                                    "Rozmova is recording or processing. Update when it's done."))
            return
        }
        updates.install()
    }

    @objc private func openSettings() {
        settings.show()
    }

    @objc private func openCabinet() {
        cabinet.show()
    }

    @objc private func reprocess() {
        let panel = NSOpenPanel()
        panel.message = tr("Обери теку запису", "Choose a recording folder")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = Prefs.recordingsFolder
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let layout = Layout(mediaFolder: folder)
        guard layout.hasTracks else {
            showError(tr("Не можу обробити цей запис", "Can't process this recording"), CocoaError(.fileNoSuchFile),
                      hint: tr("Обери теку конкретного дзвінка, наприклад «Call_2026-10-11_21-15». Якщо тека правильна, її технічні файли вже очищені, і розшифрувати заново не вийде.",
                               "Choose the folder of one call, such as “Call_2026-10-11_21-15”. If the folder is right, its technical files are already cleaned up and it can't be transcribed again."))
            return
        }
        enqueue(layout)
    }

    private func showError(_ title: String, _ error: Error, hint: String? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = [error.localizedDescription, hint].compactMap { $0 }.joined(separator: "\n\n")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
