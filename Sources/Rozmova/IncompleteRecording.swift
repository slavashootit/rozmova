import Foundation

/// Helpers for half-started or failed sessions: never throw away a folder that already has audio.
enum IncompleteRecording {
    /// AAC with only a header is tiny; a few seconds of speech are already larger.
    static let minAudioBytes = 8_000

    static func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// True when mic, system, or mixdown already holds real audio — do not delete.
    static func hasRealAudio(at layout: Layout) -> Bool {
        fileSize(layout.mic) >= minAudioBytes
            || fileSize(layout.system) >= minAudioBytes
            || fileSize(layout.audio) >= minAudioBytes
            || fileSize(layout.video) >= minAudioBytes
    }

    /// Removes media / raw / history for a call that never recorded anything useful.
    @discardableResult
    static func discardIfEmpty(_ layout: Layout) -> Bool {
        guard !hasRealAudio(at: layout) else { return false }
        let fm = FileManager.default
        for url in [layout.mediaFolder, layout.raw, layout.history] {
            guard fm.fileExists(atPath: url.path) else { continue }
            try? fm.removeItem(at: url)
        }
        Log.info("Discarded empty recording folder \(layout.name)")
        return true
    }
}

/// Pure decision: did write/convert failures lose meaningful audio on a track?
enum TrackWriteHealth {
    /// Any successful write failure while the session ran means the track may be incomplete.
    static func isCompromised(failureCount: Int) -> Bool {
        failureCount > 0
    }
}
