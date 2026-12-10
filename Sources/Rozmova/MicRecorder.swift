import AVFoundation
import QuartzCore

/// Captures the default input device. If the device changes mid-call (AirPods connected),
/// AVAudioEngine stops; we restart it on the new device and TrackWriter fills the gap.
@MainActor
final class MicRecorder {
    /// Called on the main actor if a mid-call device switch could not be restarted.
    var onRestartFailure: ((Error) -> Void)?
    /// Latest peak linear amplitude from the mic tap (for process-tap silence fallback).
    private(set) var recentPeak: Float = 0

    private let engine = AVAudioEngine()
    private let writer: TrackWriter
    private var observer: NSObjectProtocol?
    let peakBox = MicPeakBox()

    init(writer: TrackWriter) {
        self.writer = writer
    }

    func start() throws {
        try startEngine()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.info("Microphone changed, restarting capture")
                do {
                    try self?.startEngine()
                } catch {
                    Log.info("Microphone restart failed: \(error.localizedDescription)")
                    self?.onRestartFailure?(error)
                }
            }
        }
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func startEngine() throws {
        engine.stop()
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(writer, peakBox))
        engine.prepare()
        try engine.start()
        // Mirror the box onto the MainActor property when asked (RecordingSession polls).
        peakBox.onChange = { [weak self] peak in
            Task { @MainActor in self?.recentPeak = peak }
        }
    }

    /// Built outside the main actor: the tap runs on an audio thread, and a closure formed in
    /// MainActor code would trip Swift's actor-isolation check there.
    nonisolated private static func tap(_ writer: TrackWriter, _ peaks: MicPeakBox) -> AVAudioNodeTapBlock {
        { buffer, when in
            peaks.note(Self.peak(of: buffer))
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
    var onChange: ((Float) -> Void)?

    func note(_ value: Float) {
        lock.lock()
        peak = max(peak * 0.9, value)
        let current = peak
        lock.unlock()
        onChange?(current)
    }

    func current() -> Float {
        lock.lock()
        defer { lock.unlock() }
        return peak
    }
}
