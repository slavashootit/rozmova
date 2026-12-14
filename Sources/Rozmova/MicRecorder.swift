import AVFoundation
import CoreAudio
import QuartzCore

/// Captures the default input device and keeps capturing when that device changes or dies.
///
/// On macOS a restarted AVAudioEngine can stay bound to the device it first opened: when AirPods
/// run flat mid-call it either stops delivering buffers or delivers pure digital silence, and the
/// person's voice is lost for the rest of the call. So every switch builds a fresh engine, and a
/// watchdog rebuilds it when buffers stop or turn into exact zeros (a real microphone always has
/// a noise floor). If the default device keeps giving zeros, capture moves to the built-in mic.
/// TrackWriter fills any gap with silence, so the timeline stays intact.
@MainActor
final class MicRecorder {
    /// Called on the main actor if a mid-call device switch could not be restarted.
    var onRestartFailure: ((Error) -> Void)?

    private var engine = AVAudioEngine()
    private let writer: TrackWriter
    private var configObserver: NSObjectProtocol?
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var watchdog: Timer?
    private var running = false
    /// Device pinned instead of the system default (built-in mic after the default went dead).
    private var pinnedDevice: AudioDeviceID?
    private var lastRebuild: Double = 0
    let peakBox = MicPeakBox()
    private let activity = MicActivityBox()

    /// No buffers for this long → the engine is stuck on a vanished device.
    private static let stallSeconds = 3.0
    /// Only exact zeros for this long → the device is dead (flat AirPods), not a quiet room.
    private static let deadSilenceSeconds = 8.0

    init(writer: TrackWriter) {
        self.writer = writer
    }

    func start() throws {
        try startEngine()
        running = true
        observeDefaultInput()
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHealth() }
        }
    }

    func stop() {
        running = false
        watchdog?.invalidate()
        watchdog = nil
        if let defaultDeviceListener {
            var address = Self.defaultInputAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main,
                                                   defaultDeviceListener)
        }
        defaultDeviceListener = nil
        tearDownEngine()
    }

    // MARK: - Engine

    private func startEngine() throws {
        let input = engine.inputNode
        if let pinnedDevice, let unit = input.audioUnit {
            var device = pinnedDevice
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                              0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr { Log.info("Could not pin microphone \(pinnedDevice): \(status)") }
        }
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noMicrophone }
        activity.reset(now: CACurrentMediaTime())
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(writer, peakBox, activity))
        engine.prepare()
        try engine.start()
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild(reason: "microphone changed") }
        }
        Log.info("Microphone capture on \(pinnedDevice.map { "device \($0)" } ?? "default input"), \(format.sampleRate) Hz")
    }

    private func tearDownEngine() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// A fresh AVAudioEngine: restarting the old one may keep it on the dead device.
    private func rebuild(reason: String) {
        guard running else { return }
        let now = CACurrentMediaTime()
        // Device switches fire several notifications in a row; one rebuild per burst is enough.
        guard now - lastRebuild > 1.5 else { return }
        lastRebuild = now
        Log.info("Rebuilding microphone capture: \(reason)")
        tearDownEngine()
        engine = AVAudioEngine()
        do {
            try startEngine()
        } catch {
            Log.info("Microphone restart failed: \(error.localizedDescription)")
            // The default may be gone entirely; the built-in mic is the last resort.
            if pinnedDevice == nil, let builtIn = Self.builtInMicrophone() {
                pinnedDevice = builtIn
                tearDownEngine()
                engine = AVAudioEngine()
                do {
                    try startEngine()
                    return
                } catch {
                    Log.info("Built-in microphone failed too: \(error.localizedDescription)")
                }
            }
            onRestartFailure?(error)
        }
    }

    private func checkHealth() {
        guard running else { return }
        let now = CACurrentMediaTime()
        let state = activity.snapshot()
        if now - state.lastBuffer > Self.stallSeconds {
            rebuild(reason: "no audio for \(Int(now - state.lastBuffer)) s")
        } else if now - state.lastSound > Self.deadSilenceSeconds {
            // Exact zeros: the device is dead. Rebuilding on it again would not help, so move to
            // the built-in mic unless that is the one already giving zeros.
            let builtIn = Self.builtInMicrophone()
            let current = pinnedDevice ?? Self.defaultInputDevice()
            if let builtIn, current != builtIn {
                pinnedDevice = builtIn
                rebuild(reason: "input gives only digital silence, switching to built-in microphone")
            } else {
                rebuild(reason: "input gives only digital silence")
            }
        }
    }

    // MARK: - Default input device

    private static var defaultInputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private func observeDefaultInput() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A new default (headphones back, or chosen by hand) wins over our fallback pin.
                self.pinnedDevice = nil
                self.rebuild(reason: "default input device changed")
            }
        }
        var address = Self.defaultInputAddress
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener) == noErr {
            defaultDeviceListener = listener
        }
    }

    private static func defaultInputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = defaultInputAddress
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    /// The Mac's own microphone: a built-in device that has input streams.
    static func builtInMicrophone() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return nil }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devices) == noErr
        else { return nil }
        for device in devices {
            var transport: UInt32 = 0
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            var transportAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                              mScope: kAudioObjectPropertyScopeGlobal,
                                                              mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(device, &transportAddress, 0, nil, &transportSize, &transport) == noErr,
                  transport == kAudioDeviceTransportTypeBuiltIn else { continue }
            var streamsAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                            mScope: kAudioDevicePropertyScopeInput,
                                                            mElement: kAudioObjectPropertyElementMain)
            var streamsSize: UInt32 = 0
            if AudioObjectGetPropertyDataSize(device, &streamsAddress, 0, nil, &streamsSize) == noErr, streamsSize > 0 {
                return device
            }
        }
        return nil
    }

    // MARK: - Tap

    /// Built outside the main actor: the tap runs on an audio thread, and a closure formed in
    /// MainActor code would trip Swift's actor-isolation check there.
    nonisolated private static func tap(_ writer: TrackWriter, _ peaks: MicPeakBox,
                                        _ activity: MicActivityBox) -> AVAudioNodeTapBlock {
        { buffer, when in
            let peak = Self.peak(of: buffer)
            peaks.note(peak)
            activity.note(peak: peak, now: CACurrentMediaTime())
            let time = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : CACurrentMediaTime()
            writer.append(buffer, at: time)
        }
    }

    nonisolated private static func peak(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        var peak: Float = 0
        for i in 0..<n {
            peak = max(peak, abs(data[i]))
        }
        return peak
    }
}

/// Shared peak from the audio-thread mic tap; read without hopping to the MainActor.
final class MicPeakBox: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: Float = 0

    func note(_ value: Float) {
        lock.lock()
        peak = max(peak * 0.9, value)
        lock.unlock()
    }

    func current() -> Float {
        lock.lock()
        defer { lock.unlock() }
        return peak
    }
}

/// When the mic tap last delivered a buffer and last heard anything but exact zeros.
final class MicActivityBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lastBuffer: Double = 0
    private var lastSound: Double = 0

    /// Anything above this is a real signal; dead devices deliver exact (or near-exact) zeros.
    static let floor: Float = 1e-6

    func reset(now: Double) {
        lock.lock()
        lastBuffer = now
        lastSound = now
        lock.unlock()
    }

    func note(peak: Float, now: Double) {
        lock.lock()
        lastBuffer = now
        if peak > Self.floor { lastSound = now }
        lock.unlock()
    }

    func snapshot() -> (lastBuffer: Double, lastSound: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (lastBuffer, lastSound)
    }
}
