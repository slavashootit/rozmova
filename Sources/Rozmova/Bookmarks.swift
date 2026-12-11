import Foundation

/// Pure helpers for "important moment" bookmarks stored as seconds from call start.
enum Bookmarks {
    /// Marks closer together than this are one moment while recording (a double press).
    static let minGap = 3.0

    /// Marks no farther apart than this are one row in the call header.
    static let clusterGap = 20.0

    struct Cluster: Equatable {
        var marks: [Double]
        var speaker: String
        var preview: String

        var start: Double { marks.first ?? 0 }
        var end: Double { marks.last ?? start }
    }

    /// Close marks collapse into one row. The words are the turn under the first mark.
    static func clusters(marks: [Double], turns: [Segment], nameOf: (String) -> String, gap: Double = clusterGap) -> [Cluster] {
        let sorted = marks.sorted()
        guard let first = sorted.first else { return [] }
        var groups: [[Double]] = [[first]]
        for mark in sorted.dropFirst() {
            if let last = groups[groups.count - 1].last, mark - last <= gap {
                groups[groups.count - 1].append(mark)
            } else {
                groups.append([mark])
            }
        }
        return groups.map { group in
            let turn = turnIndex(at: group[0], in: turns).map { turns[$0] }
            return Cluster(
                marks: group,
                speaker: turn.map { nameOf($0.speaker) } ?? "",
                preview: firstWords(turn?.text ?? "", limit: 14)
            )
        }
    }

    static func firstWords(_ text: String, limit: Int) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count > limit else { return trimmed }
        return words.prefix(limit).joined(separator: " ") + "…"
    }

    static func isNew(_ seconds: Double, after last: Double?) -> Bool {
        guard let last else { return true }
        return seconds - last >= minGap
    }

    /// A turn covers a bookmark when the mark falls inside [start, end], or is within 1.5 s of start.
    static func turnIndex(at seconds: Double, in turns: [Segment]) -> Int? {
        guard !turns.isEmpty else { return nil }
        if let exact = turns.firstIndex(where: { seconds >= $0.start && seconds <= $0.end }) {
            return exact
        }
        // Nearest turn whose start is at or before the mark.
        var best: (Int, Double)?
        for (index, turn) in turns.enumerated() {
            let delta = abs(turn.start - seconds)
            if best == nil || delta < best!.1 {
                best = (index, delta)
            }
        }
        return best?.0
    }

    static func highlights(turns: [Segment], bookmarks: [Double]) -> Set<Int> {
        var indices = Set<Int>()
        for mark in bookmarks {
            if let index = turnIndex(at: mark, in: turns) {
                indices.insert(index)
            }
        }
        return indices
    }

    /// Passages for the AI report: one block per bookmark with speaker + text.
    static func passages(bookmarks: [Double], turns: [Segment], nameOf: (String) -> String) -> [String] {
        bookmarks.compactMap { mark -> String? in
            guard let index = turnIndex(at: mark, in: turns) else { return nil }
            let turn = turns[index]
            let who = nameOf(turn.speaker)
            return "[\(Timecode.string(mark))] \(who): \(turn.text)"
        }
    }

    /// Extra user-message block; empty string when there are no bookmarks.
    static func promptBlock(passages: [String]) -> String {
        guard !passages.isEmpty else { return "" }
        let list = passages.joined(separator: "\n")
        return tr("""

        <important_moments>
        Користувач під час дзвінка позначив ці місця як важливі. Зверни на них окрему увагу в звіті (рішення, домовленості, формулювання поруч):
        \(list)
        </important_moments>
        """, """

        <important_moments>
        During the call the user marked these places as important. Pay extra attention to them in the report (decisions, agreements, nearby wording):
        \(list)
        </important_moments>
        """)
    }
}
