import Foundation

/// Turns model citations into marker numbers without dropping text we do not understand.
enum AnswerCite {
    enum Piece: Equatable {
        case text(String)
        case marker(Int)
    }

    /// `[1]` and `[1, 2]` become markers when every number is in range.
    /// `[<hit.source>]` becomes that hit's marker. Anything else, including a number
    /// past the end of the list, stays in the string so a bad parse cannot eat the answer.
    static func pieces(in text: String, hits: [AskCalls.Hit]) -> [Piece] {
        var sources: [String: Int] = [:]
        for (index, hit) in hits.enumerated() where sources[hit.source] == nil {
            sources[hit.source] = index + 1
        }
        var result: [Piece] = []
        var buffer = ""
        func flush() {
            if !buffer.isEmpty {
                result.append(.text(buffer))
                buffer = ""
            }
        }
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "[", let close = text[index...].firstIndex(of: "]"), close > text.index(after: index) {
                let inside = String(text[text.index(after: index)..<close])
                if !inside.contains("\n"), let numbers = markers(in: inside, count: hits.count, sources: sources) {
                    flush()
                    for number in numbers {
                        result.append(.marker(number))
                    }
                    index = text.index(after: close)
                    continue
                }
            }
            buffer.append(text[index])
            index = text.index(after: index)
        }
        flush()
        return result
    }

    /// The answer as plain text with recognized citations written as `[1]`.
    static func normalized(_ text: String, hits: [AskCalls.Hit]) -> String {
        pieces(in: text, hits: hits).map { piece in
            switch piece {
            case .text(let value): return value
            case .marker(let number): return "[\(number)]"
            }
        }.joined()
    }

    private static func markers(in inside: String, count: Int, sources: [String: Int]) -> [Int]? {
        let trimmed = inside.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        if parts.allSatisfy({ Int($0) != nil }) {
            let numbers = parts.compactMap(Int.init)
            guard count > 0, numbers.allSatisfy({ (1...count).contains($0) }) else { return nil }
            return numbers
        }
        if let number = sources[trimmed] { return [number] }
        return nil
    }
}

/// Passages of one answer, grouped by call. Spoken lines first, the written report last.
enum AskSources {
    struct Passage: Equatable, Identifiable {
        var number: Int
        var hit: AskCalls.Hit
        var id: Int { number }
    }

    struct Group: Equatable, Identifiable {
        var callID: String
        var title: String
        var date: String
        var passages: [Passage]
        var id: String { callID }
    }

    static func groups(hits: [AskCalls.Hit], date: (String) -> String) -> [Group] {
        var order: [String] = []
        var buckets: [String: [Passage]] = [:]
        for (index, hit) in hits.enumerated() {
            if buckets[hit.callID] == nil { order.append(hit.callID) }
            buckets[hit.callID, default: []].append(Passage(number: index + 1, hit: hit))
        }
        return order.map { id in
            let passages = (buckets[id] ?? []).sorted { lhs, rhs in
                if lhs.hit.isReport != rhs.hit.isReport { return !lhs.hit.isReport }
                return lhs.hit.start < rhs.hit.start
            }
            return Group(callID: id, title: passages.first?.hit.callTitle ?? "", date: date(id), passages: passages)
        }
    }
}
