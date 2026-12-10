import AppKit
import AVFoundation
import CoreAudio
import Foundation
import QuartzCore

enum ProcessTapError: LocalizedError {
    case unavailable
    case createTap(OSStatus)
    case createAggregate(OSStatus)
    case startDevice(OSStatus)
    case noOutputDevice
    case permissionDenied
    case otherSideSilent
    case waitingForPermission

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return tr("Запис системного звуку через process tap потребує macOS 14.2+.",
                      "Process-tap system audio needs macOS 14.2 or later.")
        case .createTap(let status):
            return tr("Не вдалося створити audio tap (\(status)).", "Couldn't create the audio tap (\(status)).")
        case .createAggregate(let status):
            return tr("Не вдалося створити aggregate-пристрій для запису (\(status)).",
                      "Couldn't create the aggregate device for recording (\(status)).")
        case .startDevice(let status):
            return tr("Не вдалося запустити запис системного звуку (\(status)).",
                      "Couldn't start system-audio capture (\(status)).")
        case .noOutputDevice:
            return tr("Немає пристрою виводу звуку для запису.", "No audio output device to record from.")
        case .permissionDenied:
            return tr("""
                Немає дозволу на запис системного звуку. Системні параметри → Приватність і безпека → \
                «Запис екрана й системного звуку» → увімкни Rozmova в розділі лише системного звуку \
                (System Audio Recording Only), потім перезапусти програму.
                """, """
                No permission to record system audio. System Settings → Privacy & Security → \
                Screen & System Audio Recording → enable Rozmova under System Audio Recording Only, \
                then restart the app.
                """)
        case .waitingForPermission:
            return tr("""
                macOS чекає на дозвіл записувати системний звук. Натисни «Дозволити» в системному вікні, \
                інакше співрозмовника не буде чути в записі. Мікрофон уже пишеться.
                """, """
                macOS is waiting for permission to record system audio. Click “Allow” in the system \
                window, or the other side won't be recorded. Your microphone is already recording.
                """)
        case .otherSideSilent:
            return tr("""
                Співрозмовника поки не чути. Якщо він уже говорить, перевір дозвіл: Системні параметри → \
                Приватність і безпека → «Запис екрана й системного звуку» → Rozmova в розділі лише системного \
                звуку (System Audio Recording Only).
                """, """
                The other side is silent so far. If they are already talking, check the permission: System \
                Settings → Privacy & Security → Screen & System Audio Recording → Rozmova under System Audio \
                Recording Only.
                """)
        }
    }
}

/// Captures another app's playback via a Core Audio process tap (macOS 14.2+), without
/// ScreenCaptureKit. Feeds the same `TrackWriter` timeline as the microphone.
@available(macOS 14.2, *)
final class ProcessTapCapture: @unchecked Sendable {
    /// Background queue if the HAL stops delivering audio.
    var onFailure: (@Sendable (Error) -> Void)?
    /// Updated whenever the active path changes (scoped → global).
    var onPathChange: (@Sendable (SystemAudioCapturePath) -> Void)?
    /// Latest mic peak (linear), set by RecordingSession from MicRecorder for silence fallback.
    var micPeakProvider: (@Sendable () -> Float)?

    private let audio: TrackWriter
    private let origin: Double
    private let bundlePrefix: String?
    private let controlQueue = DispatchQueue(label: "com.slava.rozmova.tap.control")
    private let writeQueue = DispatchQueue(label: "com.slava.rozmova.tap.write")

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tapUUID = UUID()
    private var asbd = AudioStreamBasicDescription()
    private var path: SystemAudioCapturePath = .processTap
    private var started = false
    private var stopped = false
    /// The "other side is silent" hint goes out once per call.
    private var warnedSilent = false

    private let peakLock = NSLock()
    private var tapPeak: Float = 0
    private var silentSince: Date?
    private var fallbackTimer: DispatchSourceTimer?
    private var refreshTimer: DispatchSourceTimer?
    private var lastProcessSet: Set<AudioObjectID> = []
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var sampleRateListenerDevice = AudioObjectID(kAudioObjectUnknown)
    private var sampleRateListener: AudioObjectPropertyListenerBlock?

    var currentPath: SystemAudioCapturePath { path }

    /// Live peak for meters (first-run wizard, diagnostics). Thread-safe.
    var latestPeak: Float {
        peakLock.lock()
        defer { peakLock.unlock() }
        return tapPeak
    }

    func resetPeakMeter() {
        peakLock.lock()
        tapPeak = 0
        peakLock.unlock()
    }

    static var isAvailable: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    init(audio: TrackWriter, origin: Double, bundlePrefix: String?) {
        self.audio = audio
        self.origin = origin
        self.bundlePrefix = bundlePrefix
    }

    func start() async throws {
        guard Self.isAvailable else { throw ProcessTapError.unavailable }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            controlQueue.async {
                do {
                    try self.startLocked(preferScoped: true)
                    // Stopped while the permission window was up: nothing to watch.
                    guard !self.stopped else {
                        self.teardownLocked()
                        cont.resume()
                        return
                    }
                    self.started = true
                    self.scheduleFallbackWatch()
                    self.scheduleProcessRefresh()
                    self.installDefaultOutputListener()
                    cont.resume()
                } catch {
                    self.teardownLocked()
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Stops writing at once. Taking the tap down may hang while macOS shows a permission window,
    /// so the caller waits for it only briefly.
    @MainActor func stop() async {
        stopped = true
        let teardown = Task { await self.shutDown() }
        if await Deadline.run(seconds: 2, teardown) == nil {
            Log.info("Process tap is still busy; leaving it to finish on its own")
        }
    }

    private func shutDown() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            controlQueue.async {
                self.fallbackTimer?.cancel()
                self.refreshTimer?.cancel()
                self.fallbackTimer = nil
                self.refreshTimer = nil
                self.removeListeners()
                self.teardownLocked()
                cont.resume()
            }
        }
    }

    // MARK: - Start / rebuild

    private func startLocked(preferScoped: Bool) throws {
        let processes = CoreAudioProcesses.all()
        let scoped: [AudioObjectID]
        if preferScoped, let prefix = bundlePrefix, !prefix.isEmpty {
            scoped = ProcessTapSelection.matching(
                prefix: prefix,
                processes: processes.map { ($0.id, $0.bundleID) }
            )
        } else {
            scoped = []
        }

        let useScoped = !scoped.isEmpty
        let description: CATapDescription
        if useScoped {
            description = CATapDescription(stereoMixdownOfProcesses: scoped)
            path = .processTap
            lastProcessSet = Set(scoped)
        } else {
            let selfObject = CoreAudioProcesses.objectID(forPID: getpid()).map { [$0] } ?? []
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: selfObject)
            path = .globalTap
            lastProcessSet = []
            Log.info("Process tap: no scoped processes for \(bundlePrefix ?? "nil"); using global tap")
        }
        tapUUID = UUID()
        description.uuid = tapUUID
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.name = "Rozmova Call Tap"

        var tap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &tap)
        guard tapStatus == noErr, tap != kAudioObjectUnknown else {
            throw ProcessTapError.createTap(tapStatus)
        }
        tapID = tap

        asbd = try Self.tapFormat(tapID)
        let outputUID = try Self.defaultOutputUID()
        let aggregateDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Rozmova Tap Aggregate",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID],
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ] as [String: Any],
            ],
        ]

        var aggregate = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDesc as CFDictionary, &aggregate)
        guard aggStatus == noErr, aggregate != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
            throw ProcessTapError.createAggregate(aggStatus)
        }
        aggregateID = aggregate

        var formatASBD = asbd
        guard let format = AVAudioFormat(streamDescription: &formatASBD) else {
            teardownLocked()
            throw ProcessTapError.createTap(-1)
        }
        let writer = audio
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, writeQueue) {
            [weak self] _, inInputData, inInputTime, _, _ in
            guard let self, !self.stopped else { return }
            let frameCount = Self.frameCount(list: inInputData, asbd: self.asbd)
            let peak = ProcessTapSelection.peak(of: inInputData, frames: frameCount)
            self.noteTapPeak(peak)

            guard let pcm = Self.pcmBuffer(from: inInputData, asbd: self.asbd, format: format, frames: frameCount)
            else { return }
            let now = CACurrentMediaTime()
            let seconds = ProcessTapSelection.hostSeconds(from: inInputTime.pointee, fallback: now)
            writer.append(pcm, at: seconds)
        }
        guard status == noErr, let procID else {
            teardownLocked()
            throw ProcessTapError.startDevice(status)
        }
        ioProcID = procID

        let startStatus = AudioDeviceStart(aggregateID, procID)
        guard startStatus == noErr else {
            teardownLocked()
            throw ProcessTapError.startDevice(startStatus)
        }

        installSampleRateListener(on: try Self.defaultOutputDeviceID())
        onPathChange?(path)
        Log.info("Process tap started (\(path.rawValue)), \(Int(asbd.mSampleRate)) Hz")
    }

    private func rebuildLocked(preferScoped: Bool, reason: String) {
        Log.info("Process tap rebuild: \(reason)")
        teardownLocked()
        do {
            try startLocked(preferScoped: preferScoped)
            onPathChange?(path)
        } catch {
            Log.info("Process tap rebuild failed: \(error.localizedDescription)")
            onFailure?(error)
        }
    }

    private func teardownLocked() {
        if let procID = ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
        removeSampleRateListener()
    }

    // MARK: - Silence fallback & process refresh

    private func noteTapPeak(_ peak: Float) {
        peakLock.lock()
        defer { peakLock.unlock() }
        tapPeak = max(tapPeak, peak)
        if peak >= ProcessTapSelection.silencePeak {
            silentSince = nil
        } else if silentSince == nil {
            silentSince = Date()
        }
    }

    private func scheduleFallbackWatch() {
        let timer = DispatchSource.makeTimerSource(queue: controlQueue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            self?.checkFallback()
        }
        timer.resume()
        fallbackTimer = timer
        peakLock.lock()
        silentSince = Date()
        tapPeak = 0
        peakLock.unlock()
    }

    private func checkFallback() {
        guard started, !stopped else { return }
        peakLock.lock()
        let peak = tapPeak
        let silentFor: TimeInterval
        if let since = silentSince {
            silentFor = Date().timeIntervalSince(since)
        } else {
            silentFor = 0
        }
        peakLock.unlock()
        let mic = micPeakProvider?() ?? 0
        switch path {
        case .processTap:
            if ProcessTapSelection.shouldFallbackToGlobal(tapSilentFor: silentFor, tapPeak: peak, micPeak: mic) {
                Log.info("Process tap silent while mic active — falling back to global tap")
                rebuildLocked(preferScoped: false, reason: "silence fallback")
            }
        case .globalTap:
            // Even the global tap hears nothing while you talk: most likely the audio-capture
            // permission was declined (a denied tap delivers silence instead of an error).
            if !warnedSilent, ProcessTapSelection.shouldFallbackToGlobal(
                tapSilentFor: silentFor, tapPeak: peak, micPeak: mic,
                silenceSeconds: ProcessTapSelection.silenceWarningSeconds) {
                warnedSilent = true
                Log.info("Global tap still silent while mic active — warning the user")
                onFailure?(ProcessTapError.otherSideSilent)
            }
        case .screenCaptureKit:
            break
        }
    }

    private func scheduleProcessRefresh() {
        let timer = DispatchSource.makeTimerSource(queue: controlQueue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            self?.refreshProcessesIfNeeded()
        }
        timer.resume()
        refreshTimer = timer
    }

    private func refreshProcessesIfNeeded() {
        guard started, !stopped, path == .processTap, let prefix = bundlePrefix, !prefix.isEmpty else { return }
        let processes = CoreAudioProcesses.all()
        let scoped = Set(ProcessTapSelection.matching(
            prefix: prefix,
            processes: processes.map { ($0.id, $0.bundleID) }
        ))
        guard scoped != lastProcessSet else { return }
        guard !scoped.isEmpty else { return }
        rebuildLocked(preferScoped: true, reason: "process set changed \(lastProcessSet.count) → \(scoped.count)")
    }

    // MARK: - Device / rate listeners

    private func installDefaultOutputListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.controlQueue.async {
                guard let self, self.started, !self.stopped else { return }
                self.rebuildLocked(preferScoped: self.path == .processTap, reason: "default output changed")
            }
        }
        defaultDeviceListener = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, controlQueue, block
        )
    }

    private func installSampleRateListener(on device: AudioObjectID) {
        removeSampleRateListener()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.controlQueue.async {
                guard let self, self.started, !self.stopped else { return }
                self.rebuildLocked(preferScoped: self.path == .processTap, reason: "output sample rate changed")
            }
        }
        sampleRateListener = block
        sampleRateListenerDevice = device
        AudioObjectAddPropertyListenerBlock(device, &address, controlQueue, block)
    }

    private func removeSampleRateListener() {
        guard let block = sampleRateListener, sampleRateListenerDevice != kAudioObjectUnknown else {
            sampleRateListener = nil
            return
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(sampleRateListenerDevice, &address, controlQueue, block)
        sampleRateListener = nil
        sampleRateListenerDevice = kAudioObjectUnknown
    }

    private func removeListeners() {
        if let block = defaultDeviceListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, controlQueue, block
            )
        }
        defaultDeviceListener = nil
        removeSampleRateListener()
    }

    // MARK: - HAL helpers

    private static func tapFormat(_ tap: AudioObjectID) throws -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &asbd)
        guard status == noErr else { throw ProcessTapError.createTap(status) }
        return asbd
    }

    private static func defaultOutputDeviceID() throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
        )
        guard status == noErr, device != kAudioObjectUnknown else { throw ProcessTapError.noOutputDevice }
        return device
    }

    private static func defaultOutputUID() throws -> String {
        let device = try defaultOutputDeviceID()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        guard status == noErr else { throw ProcessTapError.noOutputDevice }
        return uid as String
    }

    private static func frameCount(list: UnsafePointer<AudioBufferList>, asbd: AudioStreamBasicDescription) -> UInt32 {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = abl.first else { return 0 }
        if asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 {
            let bytes = Int(asbd.mBitsPerChannel / 8)
            guard bytes > 0 else { return 0 }
            return UInt32(Int(first.mDataByteSize) / bytes)
        }
        let bpf = Int(asbd.mBytesPerFrame)
        guard bpf > 0 else { return 0 }
        return UInt32(Int(first.mDataByteSize) / bpf)
    }

    private static func pcmBuffer(from list: UnsafePointer<AudioBufferList>,
                                  asbd: AudioStreamBasicDescription,
                                  format: AVAudioFormat,
                                  frames: UInt32) -> AVAudioPCMBuffer? {
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let channels = Int(asbd.mChannelsPerFrame)

        if asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 {
            for (index, audioBuffer) in abl.enumerated() where index < channels {
                guard let src = audioBuffer.mData, let dst = buffer.floatChannelData?[index] else { continue }
                memcpy(dst, src, Int(audioBuffer.mDataByteSize))
            }
        } else if let data = abl.first?.mData, let left = buffer.floatChannelData?[0] {
            let src = data.assumingMemoryBound(to: Float.self)
            if format.isInterleaved {
                memcpy(left, data, Int(frames) * Int(asbd.mBytesPerFrame))
            } else {
                for f in 0..<Int(frames) {
                    left[f] = src[f * channels]
                    if channels > 1, let right = buffer.floatChannelData?[1] {
                        right[f] = src[f * channels + 1]
                    }
                }
            }
        }
        return buffer
    }
}

/// Core Audio process object list (shared shape for taps and call detection).
enum CoreAudioProcesses {
    static func all() -> [(id: AudioObjectID, bundleID: String, pid: pid_t)] {
        var result: [(AudioObjectID, String, pid_t)] = []
        for object in processObjects() {
            let pid = read(object, kAudioProcessPropertyPID, pid_t(-1)) ?? -1
            let bundleID = bundleIdentifier(object)
                ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                ?? ""
            result.append((object, bundleID, pid))
        }
        return result
    }

    static func objectID(forPID pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var qualifier = pid
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &qualifier,
            &size,
            &process
        )
        guard status == noErr, process != kAudioObjectUnknown else { return nil }
        return process
    }

    private static func processObjects() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    private static func bundleIdentifier(_ object: AudioObjectID) -> String? {
        guard let unmanaged = read(object, kAudioProcessPropertyBundleID, Unmanaged<CFString>?.none) ?? nil else {
            return nil
        }
        let string = unmanaged.takeRetainedValue() as String
        return string.isEmpty ? nil : string
    }
}

