#!/usr/bin/env swift
import Foundation

/// Extracts every `tr("uk", "en")` pair from Sources for translators.
/// Usage (from repo root):
///   swift scripts/list-ui-strings.swift
///   swift scripts/list-ui-strings.swift --tsv > ui-strings.tsv
/// Does not invent new languages — only lists what already exists.

let args = CommandLine.arguments.dropFirst()
let tsv = args.contains("--tsv")
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Sources", isDirectory: true)

guard FileManager.default.fileExists(atPath: root.path) else {
    fputs("Run from the repo root (Sources/ not found).\n", stderr)
    exit(1)
}

let pattern = try! NSRegularExpression(
    pattern: #"tr\(\s*"((?:\\.|[^"\\])*)"\s*,\s*"((?:\\.|[^"\\])*)"\s*\)"#
)

struct Row: Hashable {
    let uk: String
    let en: String
    let file: String
}

var rows: [Row] = []
let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
for case let file as URL in enumerator where file.pathExtension == "swift" {
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
    let range = NSRange(text.startIndex..., in: text)
    pattern.enumerateMatches(in: text, range: range) { match, _, _ in
        guard let match, match.numberOfRanges == 3,
              let ukR = Range(match.range(at: 1), in: text),
              let enR = Range(match.range(at: 2), in: text) else { return }
        rows.append(Row(uk: String(text[ukR]), en: String(text[enR]), file: file.lastPathComponent))
    }
}

rows.sort { $0.file == $1.file ? $0.uk < $1.uk : $0.file < $1.file }

if tsv {
    print("file\tuk\ten")
    for row in rows {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\t", with: "\\t")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        print("\(row.file)\t\(esc(row.uk))\t\(esc(row.en))")
    }
} else {
    print("Found \(rows.count) tr() call(s) in Sources/")
    print("Unique (uk|en) pairs: \(Set(rows.map { $0.uk + "\0" + $0.en }).count)")
    let empty = rows.filter { $0.uk.isEmpty || $0.en.isEmpty }
    if !empty.isEmpty {
        print("WARNING: \(empty.count) call(s) with an empty side:")
        for row in empty { print("  \(row.file)") }
    }
    print("""

    To add a UI language: see CONTRIBUTING.md → “Adding a UI language”.
    Export for translators: swift scripts/list-ui-strings.swift --tsv > ui-strings.tsv
    Do not machine-translate the TSV into the app without a native-speaker pass.
    """)
}
