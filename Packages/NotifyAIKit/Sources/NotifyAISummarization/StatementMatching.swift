//
//  StatementMatching.swift
//  NotifyAISummarization
//

import Foundation
import NotifyAISupport

/// Compares a statement of a summary with the places of the text it may rest on.
///
/// Words are compared by their first five letters, as a summary names a thing in another form
/// than the conversation ("liefern" for "liefert", "Kunden" for "Kunde").
enum StatementMatching {
    /// Share of a quote's words that must occur in the passage it is taken from.
    static let minimumQuoteOverlap = 0.6

    /// The index of the candidate that contains the largest share of `terms`: at least
    /// `minimumOverlap`, and two shared words unless `terms` has only one. On a tie the
    /// earlier candidate wins.
    static func bestMatch(for terms: Set<String>, in candidates: [Set<String>], minimumOverlap: Double) -> Int? {
        guard !terms.isEmpty else { return nil }
        let minimumShared = min(2, terms.count)
        var best: (score: Double, index: Int)?
        for (index, candidate) in candidates.enumerated() {
            let shared = terms.intersection(candidate).count
            let score = Double(shared) / Double(terms.count)
            guard shared >= minimumShared, score >= minimumOverlap, score > (best?.score ?? 0) else { continue }
            best = (score, index)
        }
        return best?.index
    }

    /// The content words of a statement, cut to five letters.
    static func terms(in text: String, languageCode: String) -> Set<String> {
        let stopWords = SearchStopWords.words(for: languageCode)
        return Set(TextAnalysis.normalizedWords(in: text).compactMap { word in
            guard word.count >= 2, !stopWords.contains(word) else { return nil }
            return String(word.prefix(5))
        })
    }
}
