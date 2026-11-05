//
//  HybridRetriever.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAICore
import NotifyAISupport

/// Restrictions a question implies, e.g. "letzte Woche" or "mit Anna".
struct SearchFilters: Equatable, Sendable {
    var dateRange: DateInterval?
    /// Notes must carry one of these labels.
    var labels: [String] = []
    /// Notes must mention or involve one of these people.
    var persons: [String] = []
    var kinds: Set<NoteKind>?
    var favoritesOnly = false
    /// Not a hard filter: many meetings are recorded with the default focus.
    var preferredFocus: RecordingFocus?

    var isEmpty: Bool {
        dateRange == nil && labels.isEmpty && persons.isEmpty && kinds == nil && !favoritesOnly && preferredFocus == nil
    }
}

struct SearchRequest: Sendable {
    /// The content to look for.
    var text: String
    /// Extra terms such as synonyms from query expansion. They count less than the question itself.
    var expansions: [String] = []
    var filters = SearchFilters()
    /// The language the question is written in.
    var languageCode: String
    /// The question translated into the languages of other notes, by language code. A note in
    /// such a language is searched with the translation as well as with the question.
    var translations: [String: String] = [:]
}

/// A passage that matches a request.
struct PassageHit: Identifiable, Sendable {
    let passage: IndexedPassage
    let note: IndexedNote
    let score: Double
    var id: String { passage.id }
}

/// A note that matches a request, with the reasons shown to the user.
struct NoteHit: Identifiable, Sendable {
    let note: IndexedNote
    /// The probability that the note answers, raised for mentioned people and the preferred focus.
    let score: Double
    let reasons: [String]
    /// What the decision was made from, for learning from the user's response (`nil` for listings).
    var observation: RelevanceObservation?
    var id: UUID { note.id }
}

struct SearchResult: Sendable {
    var passages: [PassageHit] = []
    var notes: [NoteHit] = []
    /// Set when a person filter matched no note and was dropped to still find something.
    var relaxedPersons: [String] = []
    /// Set when a label filter matched no note and was dropped to still find something.
    var relaxedLabels: [String] = []
    /// Notes left after applying the filters.
    var candidateCount = 0
}

/// Finds the passages and notes that answer a request.
///
/// Every passage is described by two signals:
/// - **Coverage:** the share of the question's terms the passage contains, each weighted by
///   how rare it is among the candidate passages (inverse document frequency). It finds exact
///   names, numbers and technical terms, which meaning vectors blur.
/// - **Meaning:** the similarity of the passage's best 25-word window to the question
///   (`ContextualSentenceEmbedder`), which finds the same thing said in other words.
///
/// A learned model (`RelevanceModels`) turns both into the probability that the passage
/// answers the question; a passage answers from the model's threshold on, and a note answers
/// if one of its passages does. How much meaning and full text count, and from what values a
/// passage answers, is learned: offline on synthetic data, and on the device from what the
/// user opens and rates (`RelevanceLearning`). The threshold is what makes the answer
/// "nothing found" possible; probabilities of different models are comparable, so notes with
/// and without vectors are ranked together.
///
/// Similarities only mean something to the model learned for their embedding. Passages
/// without such vectors (no model installed, or the language has none, or an embedding no
/// model was learned for) are decided by coverage alone, with a model of its own: measured,
/// the older sentence embeddings made rankings worse, not better.
///
/// Filters are applied first; mentioned people and the preferred focus raise the score of a
/// passage that already answers.
package struct HybridRetriever: Sendable {
    let index: KnowledgeIndex
    let embedder: any SentenceEmbedding
    /// The learned decisions: in the app those adapted to the user.
    var relevance = RelevanceModels.shipped
    /// Synonyms from the query expansion count less than the question's own words. Not
    /// learned: the training data has no expansions (Apple Intelligence writes them), and
    /// they only add to the coverage of passages the question's words already describe.
    var expansionWeight = 0.4

    private let k1 = 1.2
    private let b = 0.75
    private let maximumPassagesPerNote = 3

    func search(_ request: SearchRequest, passageLimit: Int = 12, noteLimit: Int = 10) -> SearchResult {
        var request = request
        var result = SearchResult()
        let candidates = candidates(for: request.filters, result: &result)
        if !result.relaxedLabels.isEmpty {
            // The label was meant as a filter; without its notes it becomes a search term again.
            request.text = ([request.text] + result.relaxedLabels).joined(separator: " ")
        }
        return search(request, candidates: candidates, result: result, passageLimit: passageLimit, noteLimit: noteLimit)
    }

    private func search(
        _ request: SearchRequest,
        candidates: [IndexedNote],
        result: SearchResult,
        passageLimit: Int,
        noteLimit: Int
    ) -> SearchResult {
        var result = result
        result.candidateCount = candidates.count
        guard !candidates.isEmpty else { return result }

        let passages = candidates.flatMap { note in note.passages.map { (note, $0) } }
        let queryTerms = TextAnalysis.terms(in: request.text, languageCode: request.languageCode)
        let expansionTerms = request.expansions.flatMap { TextAnalysis.terms(in: $0, languageCode: request.languageCode) }

        // A request that only consists of filters ("Alle Meetings letzte Woche") lists the notes.
        guard !queryTerms.isEmpty || !expansionTerms.isEmpty else {
            return listing(candidates, result: result, filters: request.filters, noteLimit: noteLimit)
        }

        // 1. Full text: coverage of the question's terms, BM25 to break ties.
        let lexical = lexicalScores(for: request, queryTerms: queryTerms, expansionTerms: expansionTerms, notes: candidates, passageCount: passages.count)
        // 2. Meaning: the best window of each passage.
        let semantic = semanticScores(of: candidates, passageCount: passages.count, for: request)
        // 3. One score per passage; only passages that answer remain.
        let scored = answeringPassages(passages: passages, lexical: lexical, semantic: semantic, request: request,
                                       personsRelaxed: !result.relaxedPersons.isEmpty)
        // 4. Diverse passages: at most a few per note, so one long meeting does not crowd out the rest.
        result.passages = diversePassages(scored, passages: passages, limit: passageLimit)
        // 5. Notes ranked by their best passage.
        result.notes = rankedNotes(scored, passages: passages, request: request, limit: noteLimit)
        return result
    }

    // MARK: - Steps

    struct ScoredPassage {
        let position: Int
        let score: Double
        let bm25: Double
        let observation: RelevanceObservation
    }

    /// The notes the filters allow. A label or person filter that matches no note is dropped
    /// and reported in `result.relaxedLabels` / `relaxedPersons`, so the search still finds
    /// something.
    func candidates(for filters: SearchFilters, result: inout SearchResult) -> [IndexedNote] {
        var candidates = index.notes.values.filter { matches($0, filters, includePersons: false) }
        if !filters.labels.isEmpty {
            let keys = Set(filters.labels.map(NoteLabel.key))
            let labeled = candidates.filter { note in note.labels.contains { keys.contains(NoteLabel.key($0)) } }
            if labeled.isEmpty {
                result.relaxedLabels = filters.labels
            } else {
                candidates = labeled
            }
        }
        guard !filters.persons.isEmpty else { return Array(candidates) }
        let withPersons = candidates.filter { mentions($0, anyOf: filters.persons) }
        if withPersons.isEmpty {
            result.relaxedPersons = filters.persons
            return Array(candidates)
        }
        return withPersons
    }

    /// The best window similarity of every passage, -1 for passages without vectors a model
    /// was learned for, in the order of `passages` in `search` (note by note).
    ///
    /// The question is embedded once per vector space. Notes are compared only with a
    /// question vector of their own space; one space can hold several languages.
    ///
    /// A translation into the note's language is compared too, and the better similarity
    /// counts: the model aligns languages, but not perfectly.
    func semanticScores(of notes: [IndexedNote], passageCount: Int, for request: SearchRequest) -> [Double] {
        let semanticText = ([request.text] + request.expansions).joined(separator: " ")
        var queryVectors: [String: [Float]?] = [:]
        func queryVector(in space: String, noteLanguage: String) -> [Float]? {
            if let known = queryVectors[space] { return known }
            // The question's language first: in a shared space it is the more faithful vector.
            let language = [request.languageCode, noteLanguage].first { embedder.space(for: $0) == space }
            let vector = language.flatMap { embedder.queryVector(for: semanticText, languageCode: $0)?.values }
            queryVectors[space] = vector
            return vector
        }
        var translatedVectors: [String: [Float]?] = [:]
        func translatedVector(in space: String, noteLanguage: String) -> [Float]? {
            guard noteLanguage != request.languageCode, let translation = request.translations[noteLanguage],
                  embedder.space(for: noteLanguage) == space
            else { return nil }
            if let known = translatedVectors[noteLanguage] { return known }
            let vector = embedder.queryVector(for: translation, languageCode: noteLanguage)?.values
            translatedVectors[noteLanguage] = vector
            return vector
        }

        var semantic: [Double] = []
        semantic.reserveCapacity(passageCount)
        var scratch: [Float] = []
        for note in notes {
            guard let space = note.embeddingSpace, relevance.searchDecision(for: space) != nil else {
                semantic += repeatElement(-1, count: note.passages.count)
                continue
            }
            let queries = [queryVector(in: space, noteLanguage: note.languageCode), translatedVector(in: space, noteLanguage: note.languageCode)]
                .compactMap { $0 }
            guard !queries.isEmpty else {
                semantic += repeatElement(-1, count: note.passages.count)
                continue
            }
            var best = [Float](repeating: -1, count: note.passages.count)
            for query in queries {
                let scores = note.passageVectors.bestScores(for: query, passageCount: note.passages.count, scratch: &scratch)
                best = zip(best, scores).map { max($0, $1) }
            }
            semantic += best.map(Double.init)
        }
        return semantic
    }

    /// The passages that answer the question, best first, with their score. Boosts for
    /// mentioned people and the preferred focus only reorder passages that already answer.
    private func answeringPassages(
        passages: [(IndexedNote, IndexedPassage)],
        lexical: [(coverage: Double, bm25: Double)],
        semantic: [Double],
        request: SearchRequest,
        personsRelaxed: Bool
    ) -> [ScoredPassage] {
        var scored: [ScoredPassage] = []
        for position in passages.indices {
            guard let observation = observation(of: passages[position].0, similarity: semantic[position], coverage: lexical[position].coverage),
                  let decision = relevance.decision(for: observation)
            else { continue }
            var score = decision.probability(observation.features)
            guard score >= decision.threshold else { continue }
            let (note, passage) = passages[position]
            if !request.filters.persons.isEmpty, !personsRelaxed,
               request.filters.persons.contains(where: { Self.passage(passage, of: note, mentions: $0) }) {
                score *= 1.25
            }
            if let focus = request.filters.preferredFocus, note.focus == focus {
                score *= 1.1
            }
            scored.append(ScoredPassage(position: position, score: score, bm25: lexical[position].bm25, observation: observation))
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.bm25 > $1.bm25 }
    }

    /// The signals of a passage for the model of its vectors, or for the full-text model.
    /// `nil` if no model applies or a passage without vectors shares no term with the question.
    func observation(of note: IndexedNote, similarity: Double, coverage: Double) -> RelevanceObservation? {
        if similarity > -1, let family = RelevanceModels.family(of: note.embeddingSpace), relevance.search[family] != nil {
            return RelevanceObservation(family: family, features: [max(0, similarity), coverage])
        }
        guard coverage > 0, relevance.fullTextDecision != nil else { return nil }
        return RelevanceObservation(family: RelevanceModels.fullText, features: [coverage])
    }

    private func diversePassages(
        _ scored: [ScoredPassage],
        passages: [(IndexedNote, IndexedPassage)],
        limit: Int
    ) -> [PassageHit] {
        var hits: [PassageHit] = []
        var perNote: [UUID: Int] = [:]
        for entry in scored {
            let (note, passage) = passages[entry.position]
            guard perNote[note.id, default: 0] < maximumPassagesPerNote else { continue }
            perNote[note.id, default: 0] += 1
            hits.append(PassageHit(passage: passage, note: note, score: entry.score))
            if hits.count >= limit { break }
        }
        return hits
    }

    /// Notes ranked by their best answering passage.
    private func rankedNotes(
        _ scored: [ScoredPassage],
        passages: [(IndexedNote, IndexedPassage)],
        request: SearchRequest,
        limit: Int
    ) -> [NoteHit] {
        let matchedTerms = Set(TextAnalysis.terms(in: request.text, languageCode: request.languageCode))
        var seen = Set<UUID>()
        var hits: [NoteHit] = []
        // `scored` is sorted, so a note's first entry is its best passage.
        for entry in scored where seen.insert(passages[entry.position].0.id).inserted {
            let note = passages[entry.position].0
            hits.append(NoteHit(
                note: note, score: entry.score, reasons: reasons(for: note, matchedTerms: matchedTerms, filters: request.filters),
                observation: entry.observation
            ))
            if hits.count >= limit { break }
        }
        return hits
    }

    // MARK: - Filters

    private func matches(_ note: IndexedNote, _ filters: SearchFilters, includePersons: Bool) -> Bool {
        if let range = filters.dateRange, !range.contains(note.createdAt) { return false }
        if let kinds = filters.kinds, !kinds.contains(note.kind) { return false }
        if filters.favoritesOnly, !note.isFavorite { return false }
        if includePersons, !filters.persons.isEmpty, !mentions(note, anyOf: filters.persons) { return false }
        return true
    }

    /// Whether a note involves one of the people: as participant, recognized name or in its text.
    func mentions(_ note: IndexedNote, anyOf persons: [String]) -> Bool {
        persons.contains { person in
            note.persons.contains { Self.name($0, matches: person) }
                || note.passages.contains { Self.passage($0, of: note, mentions: person) }
        }
    }

    /// "Anna" matches "Anna Schmidt" and "anna"; "Schmidt" matches "Frau Schmidt".
    package static func name(_ name: String, matches query: String) -> Bool {
        let nameWords = TextAnalysis.normalizedWords(in: name)
        let queryWords = TextAnalysis.normalizedWords(in: query)
        guard !nameWords.isEmpty, !queryWords.isEmpty else { return false }
        return queryWords.allSatisfy { nameWords.contains($0) } || nameWords.allSatisfy { queryWords.contains($0) }
    }

    /// Whether a passage contains every search term of the name. Checked on the passage's
    /// terms, so a loaded index does not read texts from disk for a person filter.
    static func passage(_ passage: IndexedPassage, of note: IndexedNote, mentions person: String) -> Bool {
        let terms = TextAnalysis.terms(in: person, languageCode: note.languageCode)
        return !terms.isEmpty && terms.allSatisfy { term in
            note.terms.id(of: term).flatMap(passage.termFrequencies.frequency(of:)) != nil
        }
    }

    // MARK: - Ranking

    /// Coverage of the question's terms and Okapi BM25 for every passage.
    ///
    /// Coverage is the sum of the inverse document frequencies of the terms a passage contains
    /// divided by that of all the question's terms (synonyms from the expansion count with
    /// `expansionWeight`), at most 1. Unlike BM25 it is comparable between questions, so one
    /// learned model can decide what answers. BM25 only breaks ties between equal
    /// probabilities, with its usual constants.
    ///
    /// Rarity is a property of the library, not of a filter: document frequencies count all
    /// passages of the index. And it is smoothed (`log((N + 1) / (df + 1)) + 1`, at least 1):
    /// with BM25's own weights, a word of the question that no note contains outweighed all
    /// others, and "Samsung: Wie hoch ist das Budget?" found nothing, because within the two
    /// Samsung notes "Budget" was everywhere and "hoch" nowhere.
    ///
    /// Walks the notes and their passages in the order of `passages` in `search` (note by
    /// note), so the scores line up with it without copying a note for every passage.
    func lexicalScores(
        queryTerms: [String],
        expansionTerms: [String],
        notes: [IndexedNote],
        passageCount: Int
    ) -> [(coverage: Double, bm25: Double)] {
        guard passageCount > 0 else { return [] }
        var weights: [String: Double] = [:]
        for term in queryTerms { weights[term, default: 0] = max(weights[term, default: 0], 1) }
        for term in expansionTerms where weights[term] == nil { weights[term] = expansionWeight }
        let weighted = Array(weights)

        // How often each query term occurs in each passage, 0 where it does not: one buffer
        // with a row per passage. The terms are looked up in each note's term list once.
        let termsCount = weighted.count
        var frequencies = [Int](repeating: 0, count: passageCount * termsCount)
        var lengths = [Int](repeating: 0, count: passageCount)
        var documentFrequency = [Int](repeating: 0, count: termsCount)
        var position = 0
        for note in notes {
            let ids = weighted.map { note.terms.id(of: $0.key) }
            for passage in note.passages {
                lengths[position] = passage.termCount
                for (term, id) in ids.enumerated() {
                    guard let id, let frequency = passage.termFrequencies.frequency(of: id) else { continue }
                    frequencies[position * termsCount + term] = frequency
                    documentFrequency[term] += 1
                }
                position += 1
            }
        }

        // A filter left out passages: count them too.
        var total = Double(passageCount)
        if notes.count < index.notes.count {
            total += countPassages(outside: notes, containing: weighted.map(\.key), into: &documentFrequency)
        }

        let averageLength = max(1, Double(lengths.reduce(0, +)) / Double(passageCount))
        let rarity = documentFrequency.map { df in log((total + 1) / (Double(df) + 1)) + 1 }
        let bm25Weights = documentFrequency.map { df in log(1 + (total - Double(df) + 0.5) / (Double(df) + 0.5)) }
        // The question's own terms make a full match; without any, its synonyms do.
        let ownTerms = weighted.indices.filter { weighted[$0].value >= 1 }
        let fullMatch = ownTerms.isEmpty
            ? weighted.indices.reduce(0) { $0 + weighted[$1].value * rarity[$1] }
            : ownTerms.reduce(0) { $0 + rarity[$1] }
        return (0..<passageCount).map { position in
            var matched = 0.0
            var bm25 = 0.0
            for (term, (_, weight)) in weighted.enumerated() {
                let frequency = frequencies[position * termsCount + term]
                guard frequency > 0 else { continue }
                matched += weight * rarity[term]
                let tf = Double(frequency)
                let normalization = tf + k1 * (1 - b + b * Double(lengths[position]) / averageLength)
                bm25 += weight * bm25Weights[term] * tf * (k1 + 1) / normalization
            }
            return (fullMatch > 0 ? min(1, matched / fullMatch) : 0, bm25)
        }
    }

    /// Adds the passages of the notes not in `candidates` that contain each term to
    /// `documentFrequency`; returns how many passages those notes have.
    private func countPassages(outside candidates: [IndexedNote], containing terms: [String], into documentFrequency: inout [Int]) -> Double {
        let candidateIDs = Set(candidates.map(\.id))
        var count = 0
        for note in index.notes.values where !candidateIDs.contains(note.id) {
            let ids = terms.map { note.terms.id(of: $0) }
            for passage in note.passages {
                for (term, id) in ids.enumerated() where id.flatMap(passage.termFrequencies.frequency(of:)) != nil {
                    documentFrequency[term] += 1
                }
            }
            count += note.passages.count
        }
        return Double(count)
    }

    private func listing(_ candidates: [IndexedNote], result: SearchResult, filters: SearchFilters, noteLimit: Int) -> SearchResult {
        var result = result
        let sorted = candidates.sorted { $0.createdAt > $1.createdAt }
        result.notes = sorted.prefix(noteLimit).map {
            NoteHit(note: $0, score: 0, reasons: reasons(for: $0, matchedTerms: [], filters: filters))
        }
        result.passages = sorted.prefix(8).compactMap { note in
            note.passages.first { $0.kind == .summary }.map { PassageHit(passage: $0, note: note, score: 0) }
        }
        return result
    }

    /// Why a note matched, in words the user understands.
    private func reasons(for note: IndexedNote, matchedTerms: Set<String>, filters: SearchFilters) -> [String] {
        var reasons: [String] = []
        let labelKeys = Set(filters.labels.map(NoteLabel.key))
        reasons += note.labels.filter { labelKeys.contains(NoteLabel.key($0)) }.map { String(localized: "Label: \($0)", bundle: .module) }
        for person in filters.persons {
            if let match = note.persons.first(where: { Self.name($0, matches: person) }) {
                reasons.append(String(localized: "Person: \(match)", bundle: .module))
            }
        }
        let keywordMatches = note.keywords.filter { keyword in
            TextAnalysis.terms(in: keyword, languageCode: note.languageCode).contains { matchedTerms.contains($0) }
        }
        reasons += keywordMatches.prefix(3).map { String(localized: "Thema: \($0)", bundle: .module) }
        if reasons.isEmpty, !matchedTerms.isEmpty {
            reasons.append(String(localized: "Inhaltlich passend", bundle: .module))
        }
        return reasons
    }
}
