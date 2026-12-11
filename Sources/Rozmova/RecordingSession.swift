import Foundation
import QuartzCore

enum RecorderError: LocalizedError {
    case noMicrophone
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .noMicrophone: return tr("Не знайшов мікрофон.", "No microphone found.")
        case .noDisplay: return tr("Не знайшов дисплей для запису.", "No display found to record.")
        }
    }
}

/// One recorded call, laid out as described in `Layout`: you, everyone else, optionally the
/// screen. All tracks start at the same `origin`.
@MainActor
final class RecordingSession {
    let folder: URL
    var layout: Layout { Layout(mediaFolder: folder) }
    /// Stop by itself when the detected call ends.
    let autoStop: Bool
    var onSystemCaptureFailure: ((Error) -> Void)?
    /// Mid-call mic device switch that could not be restarted (AirPods etc.).
    var onMicrophoneFailure: ((Error) -> Void)?
    private(set) var meta: SessionMeta
    private var origin = CACurrentMediaTime()
    private var mic: MicRecorder?
    private var system: SystemCapture?
    /// Process-tap capture when available (macOS 14.2+, audio-only). Held as AnyObject for older OS.
    private var processTap: AnyObject?
    private var writers: [TrackWriter] = []
    /// Set when a meta.json write fails; AppDelegate surfaces it once.
    private(set) var metaSaveError: Error?

    var lastBookmark: Double? { meta.bookmarks?.last }

    var elapsed: Double { CACurrentMediaTime() - origin }

    /// The call app, for recording its window / scoping the process tap.
    private let appBundleID: String?

    init(app: String, bundleID: String? = nil, title: String?, screen: Bool, autoStop: Bool) throws {
        appBundleID = bundleID
        let now = Date()
        folder = try Self.makeFolder(date: now)
        meta = SessionMeta(app: app, title: title, started: now, duration: 0,
                           language: Prefs.language, hasScreen: screen,
                           mediaFolder: folder.path, speakerNames: nil)
        self.autoStop = autoStop
    }

    func start() async throws {
        origin = CACurrentMediaTime()
        let micWriter = try TrackWriter(url: layout.mic, origin: origin)
        let systemWriter = try TrackWriter(url: layout.system, origin: origin)
        writers = [micWriter, systemWriter]

        if !meta.hasScreen, #available(macOS 14.2, *), ProcessTapCapture.isAvailable {
            let tap = ProcessTapCapture(audio: systemWriter, origin: origin, bundlePrefix: appBundleID)
            tap.onFailure = { [weak self] error in
                Task { @MainActor in self?.onSystemCaptureFailure?(error) }
            }
            tap.onPathChange = { [weak self] path in
                Task { @MainActor in
                    guard let self else { return }
                    self.meta.systemAudioCapture = path.rawValue
                    try? self.meta.save(to: self.layout)
                }
            }
            // Mic first so the silence fallback can see speech on our side.
            let mic = MicRecorder(writer: micWriter)
            mic.onRestartFailure = { [weak self] error in
                Task { @MainActor in self?.onMicrophoneFailure?(error) }
            }
            do {
                try mic.start()
            } catch {
                throw error
            }
            self.mic = mic
            let peakBox = mic.peakBox
            tap.micPeakProvider = { peakBox.current() }
            self.processTap = tap
            // The first time, macOS asks for permission and the tap does not return until the
            // person answers. The recording must not wait: it has to be stoppable meanwhile.
            let starting = Task { try await tap.start() }
            switch await Deadline.run(seconds: 3, starting) {
            case .success:
                break
            case .failure(let error):
                mic.stop()
                self.mic = nil
                self.processTap = nil
                throw error
            case nil:
                onSystemCaptureFailure?(ProcessTapError.waitingForPermission)
                Task { @MainActor [weak self] in
                    if case .failure(let error) = await starting.result {
                        self?.onSystemCaptureFailure?(error)
                    }
                }
            }
            meta.systemAudioCapture = tap.currentPath.rawValue
        } else {
            let system = SystemCapture(audio: systemWriter, screen: meta.hasScreen ? layout : nil, origin: origin,
                                       source: Prefs.captureSource, appBundleID: appBundleID)
            system.onFailure = { [weak self] error in
                Task { @MainActor in self?.onSystemCaptureFailure?(error) }
            }
            try await system.start()
            self.system = system
            meta.systemAudioCapture = SystemAudioCapturePath.screenCaptureKit.rawValue

            let mic = MicRecorder(writer: micWriter)
            mic.onRestartFailure = { [weak self] error in
                Task { @MainActor in self?.onMicrophoneFailure?(error) }
            }
            do {
                try mic.start()
            } catch {
                await system.stop()
                throw error
            }
            self.mic = mic
        }
        try meta.save(to: layout)
    }

    @discardableResult
    func stop() async -> SessionMeta {
        mic?.stop()
        mic = nil
        await system?.stop()
        if #available(macOS 14.2, *), let tap = processTap as? ProcessTapCapture {
            meta.systemAudioCapture = tap.currentPath.rawValue
            await tap.stop()
        }
        // Snapshot failures before close clears the writers' usefulness for UI.
        if writers.count >= 2 {
            let micSnap = writers[0].snapshot()
            let sysSnap = writers[1].snapshot()
            if TrackWriteHealth.isCompromised(failureCount: micSnap.failures) {
                meta.micWriteFailures = micSnap.failures
            }
            if TrackWriteHealth.isCompromised(failureCount: sysSnap.failures) {
                meta.systemWriteFailures = sysSnap.failures
            }
        }
        writers.forEach { $0.close() }
        writers = []
        meta.duration = elapsed
        system = nil
        processTap = nil
        do {
            try meta.save(to: layout)
        } catch {
            Log.info("meta.json save failed: \(error.localizedDescription)")
            metaSaveError = error
        }
        return meta
    }

    /// Bookmark the current moment (seconds from session start). Returns the time, or nil when
    /// it is a repeat of the last mark (a second press, or the shortcut firing twice).
    @discardableResult
    func markMoment() -> Double? {
        var marks = meta.bookmarks ?? []
        let now = elapsed
        guard Bookmarks.isNew(now, after: marks.last) else { return nil }
        marks.append(now)
        meta.bookmarks = marks
        do {
            try meta.save(to: layout)
        } catch {
            Log.info("Bookmark meta save failed: \(error.localizedDescription)")
            metaSaveError = error
        }
        return now
    }

    /// <recordings>/Call_2026-10-11_21-15, with _2, _3... if that minute is taken anywhere.
    private static func makeFolder(date: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        let base = "Call_\(formatter.string(from: date))"
        let fm = FileManager.default
        func taken(_ url: URL) -> Bool {
            let layout = Layout(mediaFolder: url)
            return [url, layout.raw, layout.history].contains { fm.fileExists(atPath: $0.path) }
        }
        var url = Prefs.recordingsFolder.appendingPathComponent(base, isDirectory: true)
        var index = 2
        while taken(url) {
            url = Prefs.recordingsFolder.appendingPathComponent("\(base)_\(index)", isDirectory: true)
            index += 1
        }
        let layout = Layout(mediaFolder: url)
        for folder in [url, layout.raw, layout.history] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return url
    }
}
