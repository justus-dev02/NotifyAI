//
//  NoteQuestionAnswering+Language.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAISupport

extension NoteQuestionAnswering {
    /// The search for a question in the language it is written in: an English question to
    /// German notes is embedded as English and translated for the German notes' words.
    func searchRequest(for question: String, plan: QueryPlan, index: KnowledgeIndex) async -> SearchRequest {
        let questionLanguage = TextAnalysis.language(
            of: question,
            among: index.noteLanguages,
            fallback: settings.transcription.language.languageCode
        )
        var request = SearchRequest(
            text: plan.searchText,
            expansions: plan.expansions,
            filters: plan.filters,
            languageCode: questionLanguage
        )
        request.translations = await translations(of: plan.searchText, from: questionLanguage, to: index.noteLanguages)
        return request
    }

    /// The search text in every other language of the notes the device can translate into.
    func translations(of text: String, from source: String, to languages: Set<String>) async -> [String: String] {
        guard !TextAnalysis.normalizedWords(in: text).isEmpty else { return [:] }
        var translations: [String: String] = [:]
        for language in languages.subtracting([source]).sorted() {
            if let translation = await translator.translate(text, from: source, to: language) {
                translations[language] = translation
            }
        }
        return translations
    }
}
