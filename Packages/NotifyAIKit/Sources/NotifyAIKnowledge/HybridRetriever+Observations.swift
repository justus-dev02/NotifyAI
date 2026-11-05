//
//  HybridRetriever+Observations.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAISupport

extension HybridRetriever {
    /// The signals of every passage of every candidate note for a request, before any model
    /// decides: what the relevance models are trained on (`RelevanceTrainingTests`).
    /// Passages no model applies to are left out; notes keep their order of the index.
    func observations(for request: SearchRequest) -> [(note: IndexedNote, observations: [RelevanceObservation])] {
        var result = SearchResult()
        let notes = candidates(for: request.filters, result: &result)
        let passageCount = notes.reduce(0) { $0 + $1.passages.count }
        let queryTerms = TextAnalysis.terms(in: request.text, languageCode: request.languageCode)
        let expansionTerms = request.expansions.flatMap { TextAnalysis.terms(in: $0, languageCode: request.languageCode) }
        let lexical = lexicalScores(for: request, queryTerms: queryTerms, expansionTerms: expansionTerms, notes: notes, passageCount: passageCount)
        let semantic = semanticScores(of: notes, passageCount: passageCount, for: request)
        var position = 0
        return notes.map { note in
            let observations = note.passages.indices.compactMap { _ -> RelevanceObservation? in
                defer { position += 1 }
                return observation(of: note, similarity: semantic[position], coverage: lexical[position].coverage)
            }
            return (note, observations)
        }
    }
}
