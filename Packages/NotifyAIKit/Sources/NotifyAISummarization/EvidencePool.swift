//
//  EvidencePool.swift
//  NotifyAISummarization
//

import Foundation
import NotifyAICore

/// The quotes of statements made from the text itself, for statements made later from notes.
///
/// A request that sees the text quotes it for every key point, decision and open question.
/// Requests that only see notes about the text (merging notes, the final summary of a long
/// text, combining chapters) cannot, and sending the quotes along would cost much of the
/// model's small context. Their statements take the quote of the noted statement they were
/// made from instead: the one that shares most of their words. `SummaryGrounding` then
/// checks that quote against the text like any other.
struct EvidencePool: Sendable {
    private struct Entry: Sendable {
        /// The words of the statement and of its quote: a later statement may take up either.
        let terms: Set<String>
        let quote: String
    }

    /// Share of a later statement's words that must occur in the noted statement or its quote.
    static let minimumOverlap = 0.5

    let languageCode: String
    private var entries: [Entry] = []

    init(languageCode: String) {
        self.languageCode = languageCode
    }

    var isEmpty: Bool { entries.isEmpty }

    mutating func add(_ statement: String, quote: String) {
        let quote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty else { return }
        let terms = StatementMatching.terms(in: statement, languageCode: languageCode)
            .union(StatementMatching.terms(in: quote, languageCode: languageCode))
        entries.append(Entry(terms: terms, quote: quote))
    }

    /// Quotes by statement text, in a fixed order so equal matches are resolved the same way
    /// every time.
    mutating func add(_ evidence: [String: String]) {
        for statement in evidence.keys.sorted() {
            add(statement, quote: evidence[statement] ?? "")
        }
    }

    /// The statements of a chapter digest. The extractive fallback takes its statements from
    /// the transcript word for word, so they are their own quotes.
    mutating func add(_ digest: ChapterDigest) {
        add(digest.evidence)
        guard digest.source == .extractive else { return }
        for statement in digest.quotedStatements where digest.evidence[statement] == nil {
            add(statement, quote: statement)
        }
    }

    /// The quote of the noted statement that `statement` was most likely made from.
    func quote(for statement: String) -> String? {
        let terms = StatementMatching.terms(in: statement, languageCode: languageCode)
        return StatementMatching.bestMatch(for: terms, in: entries.map(\.terms), minimumOverlap: Self.minimumOverlap)
            .map { entries[$0].quote }
    }

    /// The quotes of the given statements, by statement text; statements without a match
    /// have none.
    func evidence(for statements: [String]) -> [String: String] {
        var evidence: [String: String] = [:]
        for statement in statements where evidence[statement] == nil {
            if let quote = quote(for: statement) {
                evidence[statement] = quote
            }
        }
        return evidence
    }
}

extension NoteSummary {
    /// The key points, decisions and open questions: everything that carries a quote.
    var quotedStatements: [String] {
        outline.map(\.text) + keyPoints + decisions + openQuestions
    }
}

extension ChapterDigest {
    var quotedStatements: [String] {
        keyPoints + decisions + openQuestions
    }
}
