//
//  HybridRetriever+Translations.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAISupport

extension HybridRetriever {
    /// Coverage and BM25 for every passage, in the order of `passages` in `search`. Notes in a
    /// language the question was translated into are scored with the translation's terms
    /// when they cover more: a German note shares no words with an English question.
    func lexicalScores(
        for request: SearchRequest,
        queryTerms: [String],
        expansionTerms: [String],
        notes: [IndexedNote],
        passageCount: Int
    ) -> [(coverage: Double, bm25: Double)] {
        var scores = lexicalScores(queryTerms: queryTerms, expansionTerms: expansionTerms, notes: notes, passageCount: passageCount)
        for (language, translation) in request.translations where language != request.languageCode {
            let positions = notes.indices.filter { notes[$0].languageCode == language }
            let terms = TextAnalysis.terms(in: translation, languageCode: language)
            guard !positions.isEmpty, !terms.isEmpty else { continue }
            let group = positions.map { notes[$0] }
            let translated = lexicalScores(
                queryTerms: terms,
                expansionTerms: [],
                notes: group,
                passageCount: group.reduce(0) { $0 + $1.passages.count }
            )
            // Where each note's passages start in `scores`.
            var starts: [Int] = []
            var start = 0
            for note in notes {
                starts.append(start)
                start += note.passages.count
            }
            var offset = 0
            for position in positions {
                for passage in 0..<notes[position].passages.count {
                    let index = starts[position] + passage
                    if translated[offset + passage].coverage > scores[index].coverage {
                        scores[index] = translated[offset + passage]
                    }
                }
                offset += notes[position].passages.count
            }
        }
        return scores
    }
}
