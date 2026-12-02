//
//  AnswerGrounding.swift
//  NotifyAIKnowledge
//

import Foundation
import NaturalLanguage
import NotifyAISupport

/// Checks whether a generated answer stays with its sources.
///
/// The language model answers from the passages it is given, and it can still add what is not
/// there: a number, a name, a claim. Every sentence of the answer is held against the text of
/// the sources:
/// - **Numbers** (amounts, dates, counts) must stand in the sources. A wrong number is the
///   most harmful and the easiest invention to catch.
/// - **Terms:** the share of the sentence's content words (`TextAnalysis.terms`) that occur in
///   the sources must reach `minimumSupport`. A paraphrase shares fewer words than a quote, so
///   the bar is low; it catches sentences that have nothing to do with the sources, not
///   careful rewording.
///
/// This is a cheap check on the device, not a proof: it cannot see a sentence that reuses the
/// sources' words and turns their meaning around. `docs/Quality.md` has what it detects and
/// what it flags wrongly, measured on `AnswerGroundingTests`.
struct AnswerGrounding: Sendable {
    struct Sentence: Equatable, Sendable {
        let text: String
        /// The share of its terms found in the sources, 0…1.
        let support: Double
        /// Numbers of the sentence that the sources do not contain.
        let missingNumbers: [String]

        func isSupported(minimumSupport: Double) -> Bool {
            missingNumbers.isEmpty && support >= minimumSupport
        }
    }

    /// Below this share of terms found in the sources a sentence counts as unsupported.
    static let defaultMinimumSupport = 0.34
    /// Sentences with fewer terms ("Ja.", "Das stimmt.") say too little to check.
    static let minimumTerms = 2

    let minimumSupport: Double

    init(minimumSupport: Double = Self.defaultMinimumSupport) {
        self.minimumSupport = minimumSupport
    }

    /// The sentences of `answer` that could be checked, each with its support.
    func assess(_ answer: String, against sources: [String], languageCode: String) -> [Sentence] {
        let sourceText = sources.joined(separator: " ")
        let sourceTerms = Set(TextAnalysis.terms(in: sourceText, languageCode: languageCode))
        let sourceNumbers = Set(Self.numbers(in: sourceText))
        return Self.sentences(of: answer).compactMap { sentence in
            let terms = Set(TextAnalysis.terms(in: sentence, languageCode: languageCode))
            let numbers = Self.numbers(in: sentence)
            guard terms.count >= Self.minimumTerms || !numbers.isEmpty else { return nil }
            let found = terms.filter(sourceTerms.contains).count
            return Sentence(
                text: sentence,
                support: terms.isEmpty ? 1 : Double(found) / Double(terms.count),
                missingNumbers: numbers.filter { !sourceNumbers.contains($0) }
            )
        }
    }

    /// The sentences the sources do not back.
    func unsupported(in answer: String, against sources: [String], languageCode: String) -> [Sentence] {
        assess(answer, against: sources, languageCode: languageCode).filter { !$0.isSupported(minimumSupport: minimumSupport) }
    }

    // MARK: - Text

    static func sentences(of text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            return true
        }
        return sentences
    }

    /// The numbers of a text as plain digit strings: "12.000 €" and "12000" are one number,
    /// "3,5" and "3.5" too.
    static func numbers(in text: String) -> [String] {
        var numbers: [String] = []
        var current = ""
        func finish() {
            let trimmed = current.trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
            if !trimmed.isEmpty { numbers.append(normalized(trimmed)) }
            current = ""
        }
        for character in text {
            if character.isNumber || (!current.isEmpty && (character == "." || character == ",")) {
                current.append(character)
            } else {
                finish()
            }
        }
        finish()
        return numbers
    }

    /// "12.000" (thousands) → "12000"; "3,5" / "3.5" (decimals) → "3.5".
    private static func normalized(_ number: String) -> String {
        let parts = number.split(whereSeparator: { $0 == "." || $0 == "," }).map(String.init)
        guard parts.count > 1, let last = parts.last else { return number }
        let isThousands = parts.dropFirst().allSatisfy { $0.count == 3 } && number.filter({ $0 == "," || $0 == "." }).count >= 1
            && (parts.count > 2 || parts[1].count == 3)
        return isThousands ? parts.joined() : parts.dropLast().joined() + "." + last
    }
}
