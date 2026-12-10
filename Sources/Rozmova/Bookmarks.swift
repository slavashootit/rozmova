import Foundation

/// Pure helpers for "important moment" bookmarks stored as seconds from call start.
enum Bookmarks {
    /// Marks closer together than this are one moment.
    static let minGap = 3.0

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
