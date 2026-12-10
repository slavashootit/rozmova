import AppKit
import Foundation
import UniformTypeIdentifiers

/// Formats a call for Markdown / SRT / VTT / plain TXT export.
enum CallExport {
    enum Kind: String, CaseIterable {
        case markdown, srt, vtt, txt

        var fileExtension: String {
            switch self {
            case .markdown: return "md"
            case .srt: return "srt"
            case .vtt: return "vtt"
            case .txt: return "txt"
            }
        }

        var title: String {
            switch self {
            case .markdown: return "Markdown"
            case .srt: return "SRT"
            case .vtt: return "VTT"
            case .txt: return "TXT"
            }
        }

        var contentType: UTType {
            switch self {
            case .markdown: return UTType(filenameExtension: "md") ?? .plainText
            case .srt: return UTType(filenameExtension: "srt") ?? .plainText
            case .vtt: return UTType(filenameExtension: "vtt") ?? .plainText
            case .txt: return .plainText
            }
        }
    }

    /// Soft wrap for subtitle lines: max ~42 chars, up to 2 lines per cue.
    static let subtitleLineLimit = 42
    static let subtitleMaxLines = 2

    static func markdown(call: CallRecord, summary: String?) -> String {
        var lines: [String] = []
        lines.append("# \(call.title)")
        lines.append("")
        lines.append(tr("- **Дата:** \(Format.day(call.meta.started)), \(Format.timeRange(call.meta.started, call.meta.duration))",
                        "- **Date:** \(Format.day(call.meta.started)), \(Format.timeRange(call.meta.started, call.meta.duration))"))
        let people = call.speakers.map { call.name(of: $0) }.joined(separator: ", ")
        if !people.isEmpty {
            lines.append(tr("- **Учасники:** \(people)", "- **Participants:** \(people)"))
        }
        lines.append(tr("- **Застосунок:** \(Labels.app(call.meta.app))", "- **App:** \(Labels.app(call.meta.app))"))
        if let marks = call.meta.bookmarks, !marks.isEmpty {
            lines.append("")
            lines.append(tr("## Важливі моменти", "## Important moments"))
            for mark in marks {
                lines.append("- \(Timecode.string(mark))")
            }
        }
        if let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append(tr("## Звіт", "## Report"))
            lines.append("")
            lines.append(summary.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if !call.turns.isEmpty {
            lines.append("")
            lines.append(tr("## Розшифровка", "## Transcript"))
            lines.append("")
            for turn in call.turns {
                lines.append("**[\(Timecode.string(turn.start))] \(call.name(of: turn.speaker)):** \(turn.text)")
                lines.append("")
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    static func plainText(call: CallRecord) -> String {
        call.clipboardText + "\n"
    }

    static func srt(turns: [Segment], nameOf: (String) -> String) -> String {
        var blocks: [String] = []
        for (index, cue) in subtitleCues(turns: turns, nameOf: nameOf).enumerated() {
            blocks.append("""
            \(index + 1)
            \(srtTime(cue.start)) --> \(srtTime(cue.end))
            \(cue.text)
            """)
        }
        return blocks.isEmpty ? "" : blocks.joined(separator: "\n\n") + "\n"
    }

    static func vtt(turns: [Segment], nameOf: (String) -> String) -> String {
        var lines = ["WEBVTT", ""]
        for cue in subtitleCues(turns: turns, nameOf: nameOf) {
            lines.append("\(vttTime(cue.start)) --> \(vttTime(cue.end))")
            lines.append(escapeVTT(cue.text))
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Escape cue payload for WebVTT (not timestamps). Replace `-->` before `&`/`</>` so it stays intact.
    static func escapeVTT(_ text: String) -> String {
        text
            .replacingOccurrences(of: "-->", with: "→")
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    struct Cue: Equatable {
        var start: Double
        var end: Double
        var text: String
    }

    /// One turn may become several cues (≤2×42). Times split by text length; end clamped to next turn.
    static func subtitleCues(turns: [Segment], nameOf: (String) -> String) -> [Cue] {
        var cues: [Cue] = []
        for (index, turn) in turns.enumerated() {
            let body = "\(nameOf(turn.speaker)): \(turn.text)"
            let blocks = cueTexts(from: body)
            guard !blocks.isEmpty else { continue }
            let nextStart = index + 1 < turns.count ? turns[index + 1].start : .infinity
            let turnEnd = min(max(turn.end, turn.start + 0.5), nextStart)
            let span = max(turnEnd - turn.start, 0.5)
            let weights = blocks.map { Double(max($0.replacingOccurrences(of: "\n", with: "").count, 1)) }
            let totalWeight = weights.reduce(0, +)
            var cursor = turn.start
            for (blockIndex, block) in blocks.enumerated() {
                let share = weights[blockIndex] / totalWeight
                var end = blockIndex == blocks.count - 1 ? turnEnd : cursor + span * share
                end = min(end, nextStart)
                if end <= cursor {
                    end = min(cursor + 0.2, nextStart > cursor ? nextStart : cursor + 0.2)
                }
                cues.append(Cue(start: cursor, end: end, text: block))
                cursor = end
            }
        }
        return cues
    }

    /// Pack words into cue payloads of at most two 42-char lines. Never drops text.
    static func cueTexts(from text: String) -> [String] {
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !words.isEmpty else { return [] }
        // Oversized tokens are split so nothing is truncated away.
        var pieces: [String] = []
        for word in words {
            if word.count <= subtitleLineLimit {
                pieces.append(word)
            } else {
                var rest = word
                while !rest.isEmpty {
                    let end = rest.index(rest.startIndex, offsetBy: subtitleLineLimit, limitedBy: rest.endIndex) ?? rest.endIndex
                    pieces.append(String(rest[..<end]))
                    rest = String(rest[end...])
                }
            }
        }
        var cues: [String] = []
        var lines: [String] = []
        var current = ""
        for piece in pieces {
            let candidate = current.isEmpty ? piece : current + " " + piece
            if candidate.count <= subtitleLineLimit {
                current = candidate
                continue
            }
            if !current.isEmpty {
                lines.append(current)
                current = piece
            } else {
                lines.append(piece)
                current = ""
            }
            if lines.count == subtitleMaxLines {
                cues.append(lines.joined(separator: "\n"))
                lines = []
            }
        }
        if !current.isEmpty {
            lines.append(current)
        }
        if !lines.isEmpty {
            cues.append(lines.joined(separator: "\n"))
        }
        return cues
    }

    /// Legacy single-block wrap used by older tests: first cue only (prefer `cueTexts`).
    static func wrapSubtitle(_ text: String) -> String {
        cueTexts(from: text).first ?? ""
    }

    static func srtTime(_ seconds: Double) -> String {
        let total = max(0, Int((seconds * 1000).rounded()))
        let ms = total % 1000
        let s = (total / 1000) % 60
        let m = (total / 60_000) % 60
        let h = total / 3_600_000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    static func vttTime(_ seconds: Double) -> String {
        let total = max(0, Int((seconds * 1000).rounded()))
        let ms = total % 1000
        let s = (total / 1000) % 60
        let m = (total / 60_000) % 60
        let h = total / 3_600_000
        return String(format: "%02d:%02d:%02d.%03d", h, m, s, ms)
    }

    static func suggestedName(for call: CallRecord) -> String {
        let safe = call.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return "\(safe) — \(call.id)"
    }

    @MainActor
    static func presentSavePanel(for call: CallRecord, format: Kind) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = suggestedName(for: call) + ".\(format.fileExtension)"
        panel.directoryURL = Prefs.recordingsFolder
        panel.canCreateDirectories = true
        panel.message = tr("Експорт · \(format.title)", "Export · \(format.title)")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text: String
        switch format {
        case .markdown:
            text = markdown(call: call, summary: Analyst.load(call.layout))
        case .txt:
            text = plainText(call: call)
        case .srt:
            text = srt(turns: call.turns, nameOf: call.name(of:))
        case .vtt:
            text = vtt(turns: call.turns, nameOf: call.name(of:))
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            Log.info("Export failed: \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = tr("Не вдалося зберегти файл", "Couldn't save the file")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}
