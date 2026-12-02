//
//  ExtractiveSummarizer.swift
//  NotifyAISummarization
//

import Foundation
import NaturalLanguage
import NotifyAICore
import NotifyAISupport

/// A summarizer without a language model, used when Apple Intelligence is unavailable.
///
/// It does not write new text. It selects the most informative sentences (term frequency
/// weighted, with a bonus for passages the user marked) and sorts sentences into decisions
/// and open questions using cue words. Its outline splits the text into consecutive parts,
/// each titled with its keywords and represented by its most informative sentence. The UI
/// labels the result accordingly.
struct ExtractiveSummarizer: Summarizer {
    private let keyPointCount = 5

    package func summarize(_ request: SummaryRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> NoteSummary {
        let spoken = Self.sentences(in: request.text).filter { $0.text.count >= 12 }
        let sentences = spoken.map(\.text)
        guard !sentences.isEmpty else {
            throw SummarizationError.emptyInput
        }

        let cues = CueWords(languageCode: request.language.languageCode)
        let ranked = rank(sentences, markedPassages: request.markedPassages, languageCode: request.language.languageCode)
        let keyPointIndices = ranked.prefix(keyPointCount).sorted()
        let keyPoints = keyPointIndices.map { sentences[$0] }

        // The user's own notes are lines, not sentences of a conversation: each line stands for
        // itself, and a colon after a word ("Aufgabe: …") is no speaker label.
        let notedLines = UserNotes.lines(of: request.userNotes)
        let decisions = (notedLines + sentences).filter { cues.matches($0, in: cues.decision) }
        let questions = (notedLines + sentences).filter { $0.hasSuffix("?") || cues.matches($0, in: cues.openQuestion) }

        progress(1)
        return NoteSummary(
            overview: ranked.prefix(2).sorted().map { sentences[$0] }.joined(separator: " "),
            outline: outline(of: sentences, ranked: ranked, languageCode: request.language.languageCode),
            keyPoints: Array(notedLines.prefix(Self.userNoteKeyPointLimit)) + keyPoints,
            decisions: Array(decisions.prefix(6)),
            openQuestions: Array(questions.prefix(5)),
            topics: topics(in: request.text, sentences: sentences),
            source: .extractive,
            keywords: TextAnalysis.keywords(in: request.text, languageCode: request.language.languageCode, limit: 3)
        )
    }

    // MARK: - The user's notes

    /// At most this many lines of the user's notes become key points; the others still count
    /// as decisions and questions where they are one.
    static let userNoteKeyPointLimit = 8

    // MARK: - Ranking

    /// Indices of `sentences`, most informative first.
    private func rank(_ sentences: [String], markedPassages: [String], languageCode: String) -> [Int] {
        let stopWords = StopWords.words(for: languageCode)
        let tokenized = sentences.map { Self.words(in: $0).filter { $0.count > 2 && !stopWords.contains($0) } }

        var frequency: [String: Int] = [:]
        for words in tokenized {
            for word in words {
                frequency[word, default: 0] += 1
            }
        }
        let markedText = markedPassages.joined(separator: " ").lowercased()

        let scores = tokenized.enumerated().map { index, words -> Double in
            guard !words.isEmpty else { return 0 }
            let termScore = words.reduce(0.0) { $0 + Double(frequency[$1, default: 0]) }
            // Dividing by the square root favours informative sentences without
            // simply preferring the longest ones.
            var score = termScore / Double(words.count).squareRoot()
            if !markedText.isEmpty, markedText.contains(sentences[index].lowercased().prefix(40)) {
                score *= 2
            }
            return score
        }
        return scores.indices.sorted { scores[$0] > scores[$1] }
    }

    // MARK: - Outline

    /// Consecutive parts of the text, about one per 8 sentences, between two and five. Each is
    /// represented by its best-ranked sentence and titled with its keywords.
    func outline(of sentences: [String], ranked: [Int], languageCode: String) -> [SummaryOutlineItem] {
        guard sentences.count >= 4 else { return [] }
        let count = min(5, max(2, sentences.count / 8))
        let size = Double(sentences.count) / Double(count)
        var rank = [Int](repeating: 0, count: sentences.count)
        for (position, index) in ranked.enumerated() {
            rank[index] = position
        }
        var seenTitles = Set<String>()
        return (0..<count).compactMap { part in
            let range = Int((Double(part) * size).rounded())..<Int((Double(part + 1) * size).rounded())
            guard let best = range.min(by: { rank[$0] < rank[$1] }) else { return nil }
            let text = sentences[range].joined(separator: " ")
            let keywords = TextAnalysis.keywords(in: text, languageCode: languageCode, limit: 2)
                .filter { seenTitles.insert($0.lowercased()).inserted }
            let title = keywords.isEmpty
                ? String(localized: "Teil \(part + 1)", bundle: .module)
                : keywords.joined(separator: ", ")
            return SummaryOutlineItem(title: title, text: sentences[best])
        }
    }

    /// Frequent nouns become topics, each with the first sentences that mention them.
    private func topics(in text: String, sentences: [String]) -> [SummaryTopic] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var counts: [String: Int] = [:]
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex,
            unit: .word,
            scheme: .lexicalClass,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            if tag == .noun {
                let noun = String(text[range])
                if noun.count > 3 {
                    counts[noun, default: 0] += 1
                }
            }
            return true
        }

        return counts
            .filter { $0.value >= 2 }
            .sorted { $0.value > $1.value }
            .prefix(4)
            .map { noun, _ in
                let points = sentences.filter { $0.localizedCaseInsensitiveContains(noun) }.prefix(3)
                return SummaryTopic(title: noun, points: Array(points))
            }
    }

    // MARK: - Helpers

    private static func words(in sentence: String) -> [String] {
        sentence.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
    }

    /// A sentence of the text with the speaker of its line.
    struct SpokenSentence {
        package let text: String
        let speaker: String?
    }

    /// The sentences of the text. A line of a transcript with speakers starts with the
    /// speaker's label ("Anna: …"); every sentence of that line belongs to that speaker.
    package static func sentences(in text: String) -> [SpokenSentence] {
        text.split(whereSeparator: \.isNewline).flatMap { line -> [SpokenSentence] in
            let (speaker, rest) = speakerLabel(of: String(line))
            return TextChunker.sentences(in: rest).map { SpokenSentence(text: $0, speaker: speaker) }
        }
    }

    /// Splits off a leading "Sprecher 1: " label added by speaker detection.
    private static func speakerLabel(of line: String) -> (speaker: String?, rest: String) {
        guard let colon = line.firstIndex(of: ":"), line.distance(from: line.startIndex, to: colon) <= 20 else {
            return (nil, line)
        }
        let label = line[..<colon].trimmingCharacters(in: .whitespaces)
        let rest = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        return (label.isEmpty ? nil : label, rest)
    }

}

/// Cue words that indicate decisions and open questions.
private struct CueWords {
    let decision: [String]
    let openQuestion: [String]

    package init(languageCode: String) {
        if languageCode == "de" {
            decision = ["beschlossen", "entschieden", "vereinbart", "festgelegt", "geeinigt", "abgemacht", "beschluss", "einigen uns"]
            openQuestion = ["unklar", "offen", "klären", "prüfen", "risiko", "problem", "bedenken"]
        } else {
            decision = ["decided", "agreed", "decision", "concluded", "approved", "settled"]
            openQuestion = ["unclear", "open question", "not sure", "risk", "issue", "concern", "clarify"]
        }
    }

    /// Matches whole words only ("problem" does not match "Problembehandlung") and ignores
    /// negated cues such as "kein Problem" or "nicht entschieden".
    func matches(_ sentence: String, in cues: [String]) -> Bool {
        let lowered = sentence.lowercased()
        return cues.contains { cue in
            let escaped = NSRegularExpression.escapedPattern(for: cue)
            guard lowered.range(of: "\\b\(escaped)\\b", options: .regularExpression) != nil else { return false }
            // A negation up to two words before the cue cancels it.
            let negated = "\\b(?:\(Self.negations))\\s+(?:\\w+\\s+)?\(escaped)\\b"
            return lowered.range(of: negated, options: .regularExpression) == nil
        }
    }

    private static let negations = ["kein", "keine", "keinen", "keinem", "keiner", "nicht", "nie", "ohne", "no", "not", "never", "without"]
        .joined(separator: "|")
}

private enum StopWords {
    static func words(for languageCode: String) -> Set<String> {
        languageCode == "de" ? german : english
    }

    private static let german: Set<String> = [
        "und", "oder", "aber", "der", "die", "das", "den", "dem", "des", "ein", "eine", "einer", "einem", "einen",
        "ist", "sind", "war", "waren", "hat", "haben", "wir", "ihr", "sie", "ich", "du", "es", "nicht", "auch",
        "mit", "für", "auf", "von", "zu", "im", "in", "an", "als", "wie", "dass", "noch", "schon", "dann", "also",
        "mal", "ja", "nein", "so", "was", "wenn", "man", "nach", "bei", "aus", "um", "über", "sich", "sein", "wird",
    ]

    private static let english: Set<String> = [
        "the", "and", "or", "but", "a", "an", "is", "are", "was", "were", "has", "have", "we", "you", "they", "i",
        "it", "not", "also", "with", "for", "on", "of", "to", "in", "at", "as", "that", "this", "then", "so",
        "what", "if", "by", "from", "about", "just", "like", "yeah", "okay", "be", "will",
    ]
}
