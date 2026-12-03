//
//  FoundationModelSummarizer+OutlineTitles.swift
//  NotifyAISummarization
//

import Foundation
import NotifyAICore
import NotifyAILanguageModels
import OSLog

extension FoundationModelSummarizer {
    /// Renames the parts of the outline ("Verlauf") with the title adapter, when the chosen
    /// model has one (`LanguageModelAdapter.outlineTitles`: Qwen3 4B). The summary's own
    /// titles stay if there is no adapter or its answer does not give every part a usable,
    /// distinct title; the rest of the summary is never changed.
    func refineOutlineTitles(of summary: inout NoteSummary, language: TranscriptionLanguage) async throws {
        guard summary.outline.count >= 2 else { return }
        let parts = summary.outline.map { item in
            OutlineTitlePrompt.Part(summary: item.text, quote: summary.evidence[item.text] ?? "")
        }
        let response: String?
        do {
            response = try await responder.respond(
                with: .outlineTitles,
                instructions: OutlineTitlePrompt.instructions,
                prompt: OutlineTitlePrompt.prompt(parts: parts, languageCode: language.languageCode)
            )
        } catch {
            try rethrowIfEndingWork(error)
            Self.logger.error("Outline titles with the adapter failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard let response else { return }
        guard let titles = OutlineTitlePrompt.titles(from: response, count: parts.count) else {
            Self.logger.notice("The adapter's outline titles were not usable; the summary's titles stay")
            return
        }
        for index in summary.outline.indices {
            summary.outline[index].title = titles[index]
        }
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "NotifyAI", category: "Summarization")
}
