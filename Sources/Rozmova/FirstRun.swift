import AVFoundation
import AppKit
import Foundation
import QuartzCore
import SwiftUI
import UserNotifications

extension Prefs {
    static var firstRunDone: Bool {
        get { UserDefaults.standard.bool(forKey: "firstRunDone") }
        set { UserDefaults.standard.set(newValue, forKey: "firstRunDone") }
    }
}

/// One-time setup wizard: permissions + a 5-second dual-level test recording.
@MainActor
final class FirstRunModel: ObservableObject {
    enum Step: Int, CaseIterable {
        case welcome, microphone, systemAudio, notifications, test, done
    }

    static let levelPass: Float = 0.02

    @Published var step: Step = .welcome
    @Published var micLevel: CGFloat = 0
    @Published var systemLevel: CGFloat = 0
    @Published var testing = false
    @Published var testPassed = false
    @Published var status = ""

    /// Auto-show only for brand-new installs. Existing History/recordings → mark done.
    static var shouldShow: Bool {
        if Prefs.firstRunDone { return false }
        let fm = FileManager.default
        let history = Prefs.historyFolder
        if let items = try? fm.contentsOfDirectory(at: history, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles]), !items.isEmpty {
            Prefs.firstRunDone = true
            return false
        }
        let recordings = Prefs.recordingsFolder
        if let items = try? fm.contentsOfDirectory(at: recordings, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles]),
           items.contains(where: { $0.lastPathComponent.hasPrefix("Call_") }) {
            Prefs.firstRunDone = true
            return false
        }
        return true
    }

    func resetForShow() {
        step = .welcome
        status = ""
        testing = false
        testPassed = false
        micLevel = 0
        systemLevel = 0
    }

    func skip() {
        Prefs.firstRunDone = true
        step = .done
    }

    func finish() {
        Prefs.firstRunDone = true
        step = .done
    }

    func next() {
        guard let index = Step.allCases.firstIndex(of: step), index + 1 < Step.allCases.count else {
            finish()
            return
        }
        step = Step.allCases[index + 1]
    }

    func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor in
                self?.status = granted
                    ? tr("Мікрофон дозволено.", "Microphone allowed.")
                    : tr("Мікрофон заборонено — увімкни в System Settings → Privacy & Security → Microphone.",
                        "Microphone denied — enable in System Settings → Privacy & Security → Microphone.")
                if granted { self?.next() }
            }
        }
    }

    func requestSystemAudio() {
        status = tr("Якщо macOS запитає дозвіл на системний звук — дозволь Rozmova (розділ System Audio Recording Only).",
                    "If macOS asks for system audio permission — allow Rozmova (System Audio Recording Only).")
        _ = MicUsers.current()
        next()
    }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            Task { @MainActor in self?.next() }
        }
    }

    func requestCalendarOptional() {
        Task { await CalendarEvents.shared.requestAccess() }
    }

    /// 5-second capture with live peaks on both meters.
    func runTest() {
        guard !testing else { return }
        testing = true
        testPassed = false
        micLevel = 0
        systemLevel = 0
        status = tr("Скажи щось у мікрофон і увімкни будь-який звук…",
                    "Say something into the mic and play any sound…")
        Task {
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("rozmova-firstrun-\(UUID().uuidString)", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: dir) }

            let origin = CACurrentMediaTime()
            var peakMic: Float = 0
            var peakSys: Float = 0

            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.inputFormat(forBus: 0)
            // installTap throws an ObjC exception on 0 Hz (denied mic / no device).
            guard format.sampleRate > 0, format.channelCount > 0 else {
                status = tr("Немає робочого мікрофона (частота 0 Гц). Дозволь мікрофон у System Settings і спробуй знову.",
                            "No working microphone (0 Hz format). Allow the mic in System Settings and try again.")
                testing = false
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                guard let data = buffer.floatChannelData?[0] else { return }
                let frames = Int(buffer.frameLength)
                var peak: Float = 0
                for i in 0..<frames { peak = max(peak, abs(data[i])) }
                peakMic = max(peakMic, peak)
                Task { @MainActor in self.micLevel = CGFloat(min(1, peak * 4)) }
            }
            do { try engine.start() } catch {
                status = error.localizedDescription
                testing = false
                return
            }

            var tapBox: AnyObject?
            var waitingForPermission = false
            if #available(macOS 14.2, *) {
                do {
                    let writer = try TrackWriter(url: dir.appendingPathComponent("sys.m4a"), origin: origin)
                    let capture = ProcessTapCapture(audio: writer, origin: origin, bundlePrefix: nil)
                    // The permission window can hold this call for as long as it stays open.
                    let starting = Task { try await capture.start() }
                    switch await Deadline.run(seconds: 15, starting) {
                    case .success:
                        capture.resetPeakMeter()
                        tapBox = capture
                    case .failure(let error):
                        throw error
                    case nil:
                        await capture.stop()
                        waitingForPermission = true
                    }
                } catch {
                    Log.info("First-run tap: \(error.localizedDescription)")
                    status = tr("Системний звук: \(error.localizedDescription)",
                                "System audio: \(error.localizedDescription)")
                }
            }

            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if #available(macOS 14.2, *), let tap = tapBox as? ProcessTapCapture {
                    let peak = tap.latestPeak
                    peakSys = max(peakSys, peak)
                    systemLevel = CGFloat(min(1, peak * 4))
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }

            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            if #available(macOS 14.2, *), let tap = tapBox as? ProcessTapCapture {
                peakSys = max(peakSys, tap.latestPeak)
                await tap.stop()
            }

            micLevel = CGFloat(min(1, peakMic * 4))
            systemLevel = CGFloat(min(1, peakSys * 4))
            let micPass = peakMic >= Self.levelPass
            let sysPass = peakSys >= Self.levelPass
            testPassed = micPass && sysPass
            testing = false
            if waitingForPermission {
                status = tr("macOS чекає на дозвіл записувати системний звук. Натисни «Дозволити» в системному вікні й запусти перевірку ще раз.",
                            "macOS is waiting for permission to record system audio. Click “Allow” in the system window and run the check again.")
            } else if testPassed {
                status = tr("Обидві сторони чути — готово.", "Both sides are audible — you're set.")
            } else if micPass, !sysPass {
                status = tr("Мікрофон ок, а системний звук тихий. Увімкни будь-який звук на Маці (музику, ролик) і натисни перевірку знову — або перевір дозвіл System Audio Recording Only.",
                            "Microphone OK, but system audio is silent. Play any sound on the Mac (music, a video) and run the check again — or verify System Audio Recording Only.")
            } else if !micPass, sysPass {
                status = tr("Системний звук ок, мікрофон майже тихий. Скажи щось і спробуй знову.",
                            "System audio OK, microphone is nearly silent. Say something and try again.")
            } else {
                status = tr("Обидві сторони тихі. Дозволь мікрофон, увімкни звук на Маці й спробуй знову.",
                            "Both sides are quiet. Allow the mic, play sound on the Mac, and try again.")
            }
        }
    }
}

@MainActor
final class FirstRunWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = FirstRunModel()

    func show() {
        model.resetForShow()
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = tr("Початок роботи з Rozmova", "Get started with Rozmova")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: FirstRunView(model: model, onClose: { [weak self] in
                Prefs.firstRunDone = true
                self?.window?.close()
            }))
            window.center()
            self.window = window
        } else {
            window?.contentView = NSHostingView(rootView: FirstRunView(model: model, onClose: { [weak self] in
                Prefs.firstRunDone = true
                self?.window?.close()
            }))
        }
        if let window { DockPresence.show(window) }
    }

    func windowWillClose(_ notification: Notification) {
        Prefs.firstRunDone = true
    }
}

private struct FirstRunView: View {
    @ObservedObject var model: FirstRunModel
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { index in
                    Capsule()
                        .fill(index == stepNumber ? Theme.accent : DS.text.opacity(index < stepNumber ? 0.4 : 0.15))
                        .frame(width: index == stepNumber ? 18 : 8, height: 8)
                }
            }
            .accessibilityHidden(true)
            .padding(.bottom, 18)
            HStack(spacing: 12) {
                Group {
                    if model.step == .welcome {
                        BrandMark(size: 24)
                    } else {
                        Image(systemName: symbol)
                    }
                }
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(DS.onAccent)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.accent))
                    .accessibilityHidden(true)
                Text(tr("Крок \(stepNumber) з 5", "Step \(stepNumber) of 5"))
                    .font(DS.font(13))
                    .foregroundStyle(DS.secondary)
            }
            .padding(.bottom, 16)
            content
            Spacer(minLength: 12)
            HStack {
                Button(tr("Пропустити", "Skip")) {
                    model.skip()
                    onClose()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Spacer()
                primaryButtons
            }
        }
        .padding(28)
        .frame(width: 520, height: 420)
        .background(DS.background)
        .dsWindow()
        .onChange(of: model.step) { step in
            if step == .done { onClose() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .welcome:
            title(tr("Rozmova пише дзвінки за тебе", "Rozmova records your calls for you"))
            Text(tr("Мікрофон і звук співрозмовника — окремими доріжками. Розшифровка на цьому Маці. Звіт — за бажанням.",
                    "Mic and the other side on separate tracks. Transcription on this Mac. Reports optional."))
                .foregroundStyle(.secondary)
        case .microphone:
            title(tr("Мікрофон", "Microphone"))
            Text(tr("Потрібен, щоб записати твій голос.", "Needed to record your voice."))
                .foregroundStyle(.secondary)
        case .systemAudio:
            title(tr("Звук співрозмовника", "Other side's audio"))
            Text(tr("macOS запитає дозвіл «лише системний звук» (без екрана). Це нормально.",
                    "macOS will ask for System Audio Recording Only (no screen). That's expected."))
                .foregroundStyle(.secondary)
        case .notifications:
            title(tr("Сповіщення", "Notifications"))
            Text(tr("Щоб знати, коли запис і розшифровка готові. Календар — за бажанням.",
                    "So you know when recording and transcript are ready. Calendar is optional."))
                .foregroundStyle(.secondary)
            Button(tr("Підключити Календар (необов'язково)", "Connect Calendar (optional)")) {
                model.requestCalendarOptional()
            }
        case .test:
            title(tr("Перевірка 5 секунд", "5-second check"))
            Text(model.status.isEmpty
                 ? tr("Скажи щось і увімкни будь-який звук на Маці.", "Say something and play any sound on the Mac.")
                 : model.status)
                .foregroundStyle(.secondary)
            meter(tr("Ти", "You"), level: model.micLevel, ok: model.micLevel > 0.08)
            meter(tr("Співрозмовник / система", "Other side / system"), level: model.systemLevel, ok: model.systemLevel > 0.08)
            if model.testPassed {
                Label(tr("Обидві сторони чути", "Both sides audible"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(DS.ok)
            }
        case .done:
            title(tr("Готово", "Done"))
        }
    }

    private var stepNumber: Int {
        switch model.step {
        case .welcome: return 1
        case .microphone: return 2
        case .systemAudio: return 3
        case .notifications: return 4
        case .test, .done: return 5
        }
    }

    private var symbol: String {
        switch model.step {
        case .welcome: return ""
        case .microphone: return "mic.fill"
        case .systemAudio: return "speaker.wave.2.fill"
        case .notifications: return "bell.fill"
        case .test: return "ear"
        case .done: return "checkmark"
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(DS.title(20)).accessibilityAddTraits(.isHeader)
    }

    private func meter(_ label: String, level: CGFloat, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(DS.font(12)).foregroundStyle(DS.secondary)
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.active)
                    Capsule().fill(DS.accent)
                        .frame(width: max(4, box.size.width * level))
                }
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(tr(ok ? "чутно" : "тихо", ok ? "audible" : "quiet"))
    }

    @ViewBuilder
    private var primaryButtons: some View {
        switch model.step {
        case .welcome:
            Button(tr("Далі", "Continue")) { model.next() }.buttonStyle(.dsPrimary)
        case .microphone:
            Button(tr("Дозволити мікрофон", "Allow Microphone")) { model.requestMicrophone() }
                .buttonStyle(.dsPrimary)
        case .systemAudio:
            Button(tr("Далі", "Continue")) { model.requestSystemAudio() }.buttonStyle(.dsPrimary)
        case .notifications:
            Button(tr("Дозволити сповіщення", "Allow Notifications")) { model.requestNotifications() }
                .buttonStyle(.dsPrimary)
        case .test:
            if model.testing {
                ProgressView().controlSize(.small)
            } else if model.testPassed {
                Button(tr("Готово", "Done")) { model.finish(); onClose() }.buttonStyle(.dsPrimary)
            } else {
                Button(tr("Почати перевірку", "Start check")) { model.runTest() }.buttonStyle(.dsPrimary)
            }
        case .done:
            EmptyView()
        }
    }
}

extension DesignShots {
    @ViewBuilder
    static func wizardScreen(_ model: FirstRunModel) -> some View {
        FirstRunView(model: model, onClose: {})
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
