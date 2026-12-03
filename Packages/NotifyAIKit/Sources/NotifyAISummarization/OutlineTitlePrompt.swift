//
//  OutlineTitlePrompt.swift
//  NotifyAISummarization
//

import Foundation

/// The request that names the parts of the outline ("Verlauf") with the title adapter.
///
/// The adapter (ml/train_title_adapter.py) learned exactly this format: the training data is
/// built from `NotifyAITests/OutlineTitlePrompt.json`, and a test compares that file with this
/// type. A change here therefore needs a new adapter, and the test says so.
package enum OutlineTitlePrompt {
    /// One part of the outline: the summarizer's sentence about it and the words of the text
    /// it rests on.
    package struct Part: Equatable, Sendable {
        package let summary: String
        package let quote: String

        package init(summary: String, quote: String) {
            self.summary = summary
            self.quote = quote
        }
    }

    package static let instructions = """
    You name the parts of a conversation or document for a timeline. \
    For every numbered part, write one title of two to five words in the language given. \
    The title names the subject of the part, with the names, products or numbers that identify it. \
    No full sentences, no generic words such as discussion, meeting, topic, update or part. \
    Every title is different. \
    Answer with one line per part: the number, a period, a space and the title. Nothing else.
    """

    /// Longest part summary and quote sent, in characters; longer ones are cut at a word.
    static let maximumSummaryLength = 300
    static let maximumQuoteLength = 200

    package static func prompt(parts: [Part], languageCode: String) -> String {
        var lines = ["Language: \(languageName(languageCode))"]
        for (index, part) in parts.enumerated() {
            lines.append("")
            lines.append("Part \(index + 1)")
            lines.append("Summary: \(shortened(part.summary, to: maximumSummaryLength))")
            if !part.quote.isEmpty {
                lines.append("Quote: \"\(shortened(part.quote, to: maximumQuoteLength))\"")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The titles of a response, in the order of the parts, or `nil` unless every part got
    /// exactly one usable title. A response that misses a part is not used at all, so the
    /// timeline never mixes titles of two requests.
    package static func titles(from response: String, count: Int) -> [String]? {
        var titles: [Int: String] = [:]
        for line in withoutReasoning(response).split(whereSeparator: \.isNewline) {
            guard let match = line.wholeMatch(of: #/\s*(\d+)\s*[.):]\s*(.+?)\s*/#),
                  let number = Int(match.1), (1...count).contains(number), titles[number] == nil
            else { continue }
            titles[number] = cleaned(String(match.2))
        }
        let ordered = (1...max(count, 1)).compactMap { titles[$0] }
        guard count > 0, ordered.count == count, ordered.allSatisfy(isUsable) else { return nil }
        // Every title is different.
        guard Set(ordered.map { $0.lowercased() }).count == count else { return nil }
        return ordered
    }

    /// One to six words and at most 60 characters: a title, not a sentence.
    static func isUsable(_ title: String) -> Bool {
        let words = title.split(separator: " ")
        return !words.isEmpty && words.count <= 6 && title.count <= 60
    }

    /// The English name of the language, as the training data writes it.
    static func languageName(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    private static func cleaned(_ title: String) -> String {
        var title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"„“”'*"))
        while let last = title.last, ".;:,".contains(last) {
            title.removeLast()
        }
        return title.trimmingCharacters(in: .whitespaces)
    }

    /// Models that think first (Qwen3) may still write an empty reasoning block.
    private static func withoutReasoning(_ text: String) -> String {
        text.replacing(#/<think>[\s\S]*?</think>/#, with: "")
    }

    private static func shortened(_ text: String, to limit: Int) -> String {
        let text = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        let end = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<end]) + " …"
    }
}
