//
//  SummaryGrounding.swift
//  NotifyAISummarization
//

import Foundation
import NotifyAICore
import NotifyAISupport

/// Keeps only the outline items, key points, decisions and open questions the text supports.
///
/// A small on-device model tends to fill every list: it invents decisions and turns a
/// question into a fact ("bleibt Söder …, oder nicht?" becomes "Söder bleibt").
///
/// Key points, decisions and open questions are checked against their quote, the words of
/// the text the model cited for them (`NoteSummary.evidence`). A statement is kept if
///
/// - its quote is found in one passage of the text (most of the quote's words occur there)
///   and the statement shares two words with that passage, its neighbouring sentences or
///   the quote (also as part of a compound: "Datei" in "Gemeindedatei"), or else
/// - the statement's own words are found in one passage, like a sentence the extractive
///   summary took from the text. A passage without a question is preferred.
///
/// An outline item describes a part of the text rather than stating a fact. It is checked like a
/// key point; when that fails, it is kept if its title and sentence share two content words with
/// the text, so a fair paraphrase of a part is not lost.
///
/// A question supports an open question, or a key point that reports the question ("Ben
/// fragt, ob …"), but never a decision or a key point that states it as a fact.
/// The points under the template's headings only need one content word of the text. It
/// runs after every summarizer, so the extractive fallback and chapter summaries follow the
/// same rules.
package struct SummaryGrounding: Sendable {
    /// Share of a quote's words that must occur in one passage.
    static let minimumQuoteOverlap = StatementMatching.minimumQuoteOverlap
    /// Share of a statement's own words that must occur in one passage when its quote is
    /// missing or not found.
    static let minimumStatementOverlap = 0.5

    /// What a statement is: it decides whether a question in the text can support it.
    enum StatementKind {
        case keyPoint, decision, openQuestion
    }

    /// A sentence of the text or two consecutive ones: statements often span a boundary.
    struct Passage: Sendable {
        /// Indices into `sentenceWords`.
        let sentences: Range<Int>
        let terms: Set<String>
        /// Whether one of its sentences is a question.
        let isQuestion: Bool
    }

    let textTerms: Set<String>
    let languageCode: String
    /// Single sentences first, so a statement found in one sentence is judged by it.
    let passages: [Passage]
    /// The normalized words of every sentence of the text.
    let sentenceWords: [[String]]

    package init(text: String, languageCode: String) {
        self.languageCode = languageCode
        textTerms = Set(TextAnalysis.terms(in: text, languageCode: languageCode))
        let sentences = TextChunker.sentences(in: text)
        sentenceWords = sentences.map(TextAnalysis.normalizedWords)
        let questions = sentences.map(Self.isQuestion)
        let singles = sentences.indices.map { index in
            Passage(
                sentences: index..<index + 1,
                terms: StatementMatching.terms(in: sentences[index], languageCode: languageCode),
                isQuestion: questions[index]
            )
        }
        let pairs = sentences.indices.dropLast().map { index in
            Passage(
                sentences: index..<index + 2,
                terms: StatementMatching.terms(in: sentences[index] + " " + sentences[index + 1], languageCode: languageCode),
                isQuestion: questions[index] || questions[index + 1]
            )
        }
        passages = singles + pairs
    }

    package func apply(to summary: NoteSummary) -> NoteSummary {
        var grounded = summary
        grounded.outline = summary.outline.filter { item in
            isSupported(item.text, quote: summary.evidence[item.text], as: .keyPoint) || describesText(item)
        }
        grounded.keyPoints = summary.keyPoints.filter { isSupported($0, quote: summary.evidence[$0], as: .keyPoint) }
        grounded.decisions = summary.decisions.filter { isSupported($0, quote: summary.evidence[$0], as: .decision) }
        grounded.openQuestions = summary.openQuestions.filter { isSupported($0, quote: summary.evidence[$0], as: .openQuestion) }
        let kept = Set(grounded.quotedStatements)
        grounded.evidence = summary.evidence.filter { kept.contains($0.key) }
        // The user's headings follow the same rule; a heading the text says nothing about stays.
        grounded.templateSections = summary.templateSections.map { section in
            SummaryTopic(id: section.id, title: section.title, points: section.points.filter(isSupported))
        }
        return grounded
    }

    /// Whether an outline item names at least two content words of the text.
    func describesText(_ item: SummaryOutlineItem) -> Bool {
        let terms = Set(TextAnalysis.terms(in: item.title + " " + item.text, languageCode: languageCode))
        return terms.count { textTerms.contains($0) } >= min(2, terms.count) && !terms.isEmpty
    }

    /// Whether the statement shares a content word with the text.
    package func isSupported(_ statement: String) -> Bool {
        let terms = TextAnalysis.terms(in: statement, languageCode: languageCode)
        return terms.contains { textTerms.contains($0) }
    }

    /// Whether the statement rests on the text: on the passage its quote comes from, or else
    /// on a passage that contains its own words.
    func isSupported(_ statement: String, quote: String?, as kind: StatementKind) -> Bool {
        let terms = StatementMatching.terms(in: statement, languageCode: languageCode)
        guard !terms.isEmpty else { return false }
        let candidates = passages.map(\.terms)

        if let quote = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty {
            let quoteTerms = StatementMatching.terms(in: quote, languageCode: languageCode)
            if let index = StatementMatching.bestMatch(for: quoteTerms, in: candidates, minimumOverlap: Self.minimumQuoteOverlap) {
                let passage = passages[index]
                // A real quote does not vouch for a statement about something else.
                if sharedCount(of: terms, around: passage, quote: quote) >= min(2, terms.count) {
                    // The quote decides: a statement that turns its question into a fact does
                    // not get a second chance through its own words. A pair of sentences only
                    // counts through the quote, it often holds a question and its answer.
                    let restsOnQuestion = Self.isQuestion(quote) || (passage.sentences.count == 1 && passage.isQuestion)
                    return isAllowed(statement, kind: kind, restsOnQuestion: restsOnQuestion)
                }
            }
        }

        // Its own words, preferably in a passage that asks nothing.
        let answers = passages.indices.filter { !passages[$0].isQuestion }
        if StatementMatching.bestMatch(for: terms, in: answers.map { passages[$0].terms }, minimumOverlap: Self.minimumStatementOverlap) != nil {
            return true
        }
        guard let index = StatementMatching.bestMatch(for: terms, in: candidates, minimumOverlap: Self.minimumStatementOverlap) else {
            return false
        }
        return isAllowed(statement, kind: kind, restsOnQuestion: passages[index].isQuestion)
    }

    /// How many of the statement's terms occur in the passage, the sentence before and after
    /// it, or the quote. A term also counts inside a longer word, as German compounds say
    /// "Gemeindedatei" where the statement says "Dateien".
    private func sharedCount(of terms: Set<String>, around passage: Passage, quote: String) -> Int {
        let range = max(0, passage.sentences.lowerBound - 1)..<min(sentenceWords.count, passage.sentences.upperBound + 1)
        let words = Set(sentenceWords[range].joined()).union(TextAnalysis.normalizedWords(in: quote))
        return terms.count { term in words.contains { $0.contains(term) } }
    }

    private func isAllowed(_ statement: String, kind: StatementKind, restsOnQuestion: Bool) -> Bool {
        guard restsOnQuestion else { return true }
        switch kind {
        case .openQuestion: return true
        case .keyPoint: return Self.reportsQuestion(statement)
        case .decision: return false
        }
    }

    // MARK: - Questions

    /// Whether a sentence asks: it ends with a question mark or a question tag ("…, oder
    /// nicht", "…, ne"), which transcripts often write without one.
    static func isQuestion(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'„“”«»….")))
        if trimmed.hasSuffix("?") { return true }
        return trimmed.lowercased().firstMatch(of: /,\s*(?:oder(?:\s+nicht)?|ne|nicht\s+wahr|gell|right|or\s+not)$/) != nil
    }

    /// Whether a statement reports a question or a guess instead of stating a fact.
    static func reportsQuestion(_ statement: String) -> Bool {
        statement.contains("?") || TextAnalysis.normalizedWords(in: statement).contains { questionWords.contains($0) }
    }

    /// Words that mark a statement as a question, a doubt or a guess (accent-free).
    static let questionWords: Set<String> = [
        "frage", "fragen", "fragt", "fragte", "fragten", "gefragt", "fraglich", "ob", "unklar", "unsicher",
        "offen", "vermutet", "vermuten", "vermutung", "spekuliert", "spekulieren", "zweifelt", "bezweifelt",
        "question", "questions", "asks", "asked", "whether", "unclear", "unsure", "wonders", "wondered",
        "suspects", "speculates", "doubts",
    ]
}
