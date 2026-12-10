import AVFoundation
import CoreAudio
import Foundation

/// How the other side's audio was captured for this call (stored in meta.json).
enum SystemAudioCapturePath: String, Codable {
    /// Core Audio process tap limited to the call app's processes (preferred audio-only).
    case processTap
    /// Core Audio global tap excluding Rozmova (fallback when scoped is silent / empty).
    case globalTap
    /// ScreenCaptureKit system audio (screen recording, or macOS &lt; 14.2).
    case screenCaptureKit
}

/// Pure helpers for process-tap capture: which Core Audio process objects to include,
/// when to fall back to a global tap, and host-time → seconds for TrackWriter.
enum ProcessTapSelection {
    /// Seconds of near-silence on the tap (while the mic has speech) before falling back.
    static let silenceFallbackSeconds: TimeInterval = 10
    /// Seconds of silence on the global tap (mic active) before hinting at the permission.
    static let silenceWarningSeconds: TimeInterval = 30
    /// Peak linear amplitude below this counts as silence on the tap.
    static let silencePeak: Float = 0.0008
    /// Mic peak above this means "someone is speaking on your side" for the fallback check.
    static let micSpeechPeak: Float = 0.01

    /// Keep process objects whose bundle id starts with `prefix` (KnownApps prefix, e.g. "com.google.Chrome").
    static func matching(prefix: String, processes: [(id: AudioObjectID, bundleID: String)]) -> [AudioObjectID] {
        let needle = prefix.lowercased()
        guard !needle.isEmpty else { return [] }
        var seen = Set<AudioObjectID>()
        var result: [AudioObjectID] = []
        for process in processes {
            let bid = process.bundleID.lowercased()
            guard bid.hasPrefix(needle), seen.insert(process.id).inserted else { continue }
            result.append(process.id)
        }
        return result
    }

    /// Scoped tap produced nothing useful; mic shows the call is alive → use a global tap.
    static func shouldFallbackToGlobal(
        tapSilentFor: TimeInterval,
        tapPeak: Float,
        micPeak: Float,
        silenceSeconds: TimeInterval = silenceFallbackSeconds
    ) -> Bool {
        guard tapSilentFor >= silenceSeconds else { return false }
        guard tapPeak < silencePeak else { return false }
        return micPeak >= micSpeechPeak
    }

    /// Same clock rule as MicRecorder: prefer host time, else a provided fallback (usually CACurrentMediaTime).
    static func hostSeconds(from timeStamp: AudioTimeStamp, fallback: Double) -> Double {
        if timeStamp.mFlags.contains(.hostTimeValid) {
            return AVAudioTime.seconds(forHostTime: timeStamp.mHostTime)
        }
        return fallback
    }

    /// Peak absolute sample from a float non-interleaved or interleaved buffer list (first channels).
    static func peak(of bufferList: UnsafePointer<AudioBufferList>, frames: UInt32) -> Float {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        var peak: Float = 0
        for buffer in abl {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let n = min(count, Int(frames) * max(Int(buffer.mNumberChannels), 1))
            for i in 0..<n {
                peak = max(peak, abs(data[i]))
            }
        }
        return peak
    }
}
