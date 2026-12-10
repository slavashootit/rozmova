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

    @Published var step: Step = .welcome
    @Published var micLevel: CGFloat = 0
    @Published var systemLevel: CGFloat = 0
    @Published var testing = false
    @Published var testPassed = false
    @Published var status = ""

    static var shouldShow: Bool { !Prefs.firstRunDone }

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
        // Touching Core Audio process list is enough to surface the permission story; the test step
        // creates a real tap.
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

    /// 5-second capture: mic via AVAudioEngine, other side via process tap when available.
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
            if #available(macOS 14.2, *) {
                do {
                    let writer = try TrackWriter(url: dir.appendingPathComponent("sys.m4a"), origin: origin)
                    let capture = ProcessTapCapture(audio: writer, origin: origin, bundlePrefix: nil)
                    try await capture.start()
                    tapBox = capture
                } catch {
                    Log.info("First-run tap: \(error.localizedDescription)")
                    status = tr("Системний звук: \(error.localizedDescription)",
                                "System audio: \(error.localizedDescription)")
                }
            }

            try? await Task.sleep(nanoseconds: 5_000_000_000)

            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            if #available(macOS 14.2, *), let tap = tapBox as? ProcessTapCapture {
                await tap.stop()
                let size = IncompleteRecording.fileSize(dir.appendingPathComponent("sys.m4a"))
                if size > 2_000 { peakSys = 0.2 }
            }

            micLevel = CGFloat(min(1, peakMic * 4))
            systemLevel = CGFloat(min(1, max(systemLevel, CGFloat(peakSys * 4))))
            let micPass = peakMic > 0.02
            let sysPass = peakSys > 0.02
            testPassed = micPass && sysPass
            testing = false
            if testPassed {
                status = tr("Обидві сторони чути — готово.", "Both sides are audible — you're set.")
            } else if micPass {
                status = tr("Мікрофон ок. Системний звук тихий — увімкни музику/дзвінок і повтори, або перевір дозвіл System Audio Recording Only.",
                            "Microphone OK. System audio is quiet — play music/a call and retry, or check System Audio Recording Only.")
            } else {
                status = tr("Мікрофон майже тихий. Перевір дозвіл і спробуй ще раз.",
                            "Microphone is nearly silent. Check permission and try again.")
            }
        }
    }
}

@MainActor
final class FirstRunWindowController {
    private var window: NSWindow?
    private let model = FirstRunModel()

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = tr("Початок роботи з Rozmova", "Get started with Rozmova")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: FirstRunView(model: model, onClose: { [weak self] in
                self?.window?.close()
            }))
            window.center()
            self.window = window
        }
        if let window { DockPresence.show(window) }
    }
}

private struct FirstRunView: View {
    @ObservedObject var model: FirstRunModel
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            content
            Spacer(minLength: 0)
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
                    .foregroundStyle(.green)
            }
        case .done:
            title(tr("Готово", "Done"))
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.title2.weight(.semibold))
    }

    private func meter(_ label: String, level: CGFloat, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(ok ? Color.green : Color.accentColor)
                        .frame(width: max(4, box.size.width * level))
                }
            }
            .frame(height: 10)
        }
    }

    @ViewBuilder
    private var primaryButtons: some View {
        switch model.step {
        case .welcome:
            Button(tr("Далі", "Continue")) { model.next() }.buttonStyle(.borderedProminent)
        case .microphone:
            Button(tr("Дозволити мікрофон", "Allow Microphone")) { model.requestMicrophone() }
                .buttonStyle(.borderedProminent)
        case .systemAudio:
            Button(tr("Далі", "Continue")) { model.requestSystemAudio() }.buttonStyle(.borderedProminent)
        case .notifications:
            Button(tr("Дозволити сповіщення", "Allow Notifications")) { model.requestNotifications() }
                .buttonStyle(.borderedProminent)
        case .test:
            if model.testing {
                ProgressView().controlSize(.small)
            } else if model.testPassed {
                Button(tr("Готово", "Done")) { model.finish(); onClose() }.buttonStyle(.borderedProminent)
            } else {
                Button(tr("Почати перевірку", "Start check")) { model.runTest() }.buttonStyle(.borderedProminent)
            }
        case .done:
            EmptyView()
        }
    }
}
