//
//  FoundationModelSummarizer.swift
//  NotifyAISummarization
//

import Foundation
import FoundationModels
import NotifyAICore
import NotifyAILanguageModels
import NotifyAISupport
import OSLog

/// Summarizes with a language model: Apple's on-device foundation model (Apple
/// Intelligence) or a model the user downloaded (`LanguageModelProvider`).
///
/// The model has a small context window (its size depends on the device and is read at run
/// time), so texts that do not fit into one request are processed map-reduce style: every
/// chunk is condensed into structured notes, the notes are merged until they fit
/// into one request, and a final request turns them into the summary. Structured output
/// (`@Generable`) replaces fragile parsing of free text.
///
/// Failures stay local: an excerpt the model cannot process (e.g. a guardrail violation)
/// is condensed from its key sentences instead, and notes that do not fit even after
/// merging are shortened. Both are recorded (`NoteSummary.processingNotes`,
/// `ChapterDigest.failedExcerpts` / `wasShortened`) and shown to the user. Only when the
/// model fails on every excerpt does the whole request fail, and `SummarizationService`
/// falls back to the extractive summary.
struct FoundationModelSummarizer: Summarizer {
    /// Sends the requests; tests replace it.
    let responder: any LanguageModelResponder
    /// Measures text in tokens; `nil` uses the model's tokenizer where available.
    private let customMeasure: TextChunker.Measure?

    package init(responder: any LanguageModelResponder = SystemLanguageModelResponder(), measure: TextChunker.Measure? = nil) {
        self.responder = responder
        self.customMeasure = measure
    }

    /// Tokens available for the input of one request (`LanguageModelEngine.inputTokenBudget`).
    /// Marked passages are part of this budget.
    var inputTokenBudget: Int { responder.inputTokenBudget }
    /// Tokens of raw text one request condenses, except for a chapter, and of one group of notes
    /// that is merged
    /// (`LanguageModelEngine.excerptTokenBudget`).
    var excerptTokenBudget: Int { responder.excerptTokenBudget }
    /// The model the requests go to.
    var engine: LanguageModelEngine { responder.engine }
    /// At most this much of the input budget goes to the passages the user marked.
    let markedPassageBudget = 400
    /// At most this many marked passages are sent with a summary / a chapter.
    private let markedPassageLimit = 8
    private let chapterMarkedPassageLimit = 5

    package func summarize(_ request: SummaryRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> NoteSummary {
        let measure = tokenMeasure
        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw SummarizationError.emptyInput
        }
        let marked = await markedSection(request.markedPassages, limit: markedPassageLimit, measure: measure)
        let userNotes = await userNotesSection(request.userNotes, measure: measure)
        // The text shares the final request with the marked passages and the user's notes.
        let finalChunker = TextChunker(budget: inputTokenBudget - marked.tokens - userNotes.tokens, measure: measure)
        var limitations = SummaryLimitations(modelName: engine.displayName)
        limitations.omittedMarkedPassages = marked.omitted
        limitations.omittedUserNoteLines = userNotes.omitted

        let generated: GeneratedSummary
        // What the template's own headings are filled from: the text, or the merged notes.
        let sectionSource: String
        // The quotes of the excerpts' statements when the final request sees only notes;
        // `nil` when it sees the text and quotes it itself.
        var notedEvidence: EvidencePool?
        // Longer raw text is condensed first even where the context would hold it.
        if await measure(text) <= min(finalChunker.budget, excerptTokenBudget) {
            progress(0.1)
            sectionSource = "Text:\n\n\(text)"
            generated = try await respond(
                generating: GeneratedSummary.self,
                instructions: Self.instructions(for: request, task: .summary),
                prompt: "Text:\n\n\(text)" + marked.text + userNotes.text
            )
        } else {
            // Map: condense every chunk.
            let chunks = await TextChunker(budget: excerptTokenBudget, measure: measure).chunks(of: text)
            let extracted = try await extractNotes(from: chunks, request: request) { fraction in
                progress(0.8 * fraction)
            }
            limitations.failedExcerpts = extracted.failed
            limitations.excerptCount = chunks.count
            notedEvidence = extracted.evidence

            // Reduce: merge notes until they fit into the final request.
            var reduced = try await reduce(extracted.notes, request: request, fitting: finalChunker)
            if reduced.text.isEmpty {
                // Nothing usable came back: summarize the beginning and say so.
                reduced = ReducedNotes(text: await finalChunker.chunks(of: text).first ?? "", isShortened: true)
                notedEvidence = nil
            }
            limitations.isShortened = reduced.isShortened
            sectionSource = "Notes covering the whole content:\n\n\(reduced.text)"
            generated = try await respond(
                generating: GeneratedSummary.self,
                instructions: Self.instructions(for: request, task: .summary),
                prompt: sectionSource + marked.text + userNotes.text
            )
        }
        var summary = generated.noteSummary(engine: engine)
        if let notedEvidence {
            summary.evidence = notedEvidence.evidence(for: summary.quotedStatements)
        }
        summary.processingNotes = limitations.messages
        try await refineOutlineTitles(of: &summary, language: request.language)
        try await fillTemplateSections(of: &summary, request: request, source: sectionSource + userNotes.text)
        progress(1)
        return summary
    }

    // MARK: - Chapters

    package func digest(_ chapter: ChapterRequest) async throws -> ChapterDigest {
        let measure = tokenMeasure
        let text = chapter.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SummarizationError.emptyInput }
        let marked = await markedSection(chapter.markedPassages, limit: chapterMarkedPassageLimit, measure: measure)
        let finalChunker = TextChunker(budget: inputTokenBudget - marked.tokens, measure: measure)

        // A chapter usually fits into one request; longer ones are condensed first.
        let source: String
        var failedExcerpts = 0
        var wasShortened = false
        var notedEvidence: EvidencePool?
        if await measure(text) <= finalChunker.budget {
            source = "Transcript of chapter \(chapter.number) of \(chapter.count):\n\n\(text)"
        } else {
            let chunks = await TextChunker(budget: excerptTokenBudget, measure: measure).chunks(of: text)
            let extracted = try await extractNotes(from: chunks, request: chapter.context) { _ in }
            failedExcerpts = extracted.failed
            notedEvidence = extracted.evidence
            var reduced = try await reduce(extracted.notes, request: chapter.context, fitting: finalChunker)
            if reduced.text.isEmpty {
                reduced = ReducedNotes(text: await finalChunker.chunks(of: text).first ?? "", isShortened: true)
                notedEvidence = nil
            }
            wasShortened = reduced.isShortened
            source = "Notes covering chapter \(chapter.number) of \(chapter.count):\n\n\(reduced.text)"
        }

        let generated = try await respond(
            generating: GeneratedChapterDigest.self,
            instructions: Self.instructions(for: chapter.context, task: .chapter),
            prompt: source + marked.text
        )
        var digest = generated.chapterDigest(engine: engine)
        if let notedEvidence {
            digest.evidence = notedEvidence.evidence(for: digest.quotedStatements)
        }
        digest.failedExcerpts = failedExcerpts
        digest.wasShortened = wasShortened
        return digest
    }

    func combine(_ chapters: [TimedDigest], request: SummaryRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> NoteSummary {
        // The chapters' digests carry no user notes; the final request adds them.
        let userNotes = await userNotesSection(request.userNotes, measure: tokenMeasure)
        let chunker = TextChunker(budget: inputTokenBudget - userNotes.tokens, measure: tokenMeasure)
        let texts = chapters.enumerated().map { index, chapter in
            Self.promptText(of: chapter, number: index + 1)
        }
        // Very long recordings: chapter notes are merged until they fit into one request.
        let notes = try await reduce(texts, request: request, fitting: chunker)
        progress(0.5)
        let source = "Chapter notes of a long recording, in chronological order:\n\n\(notes.text)"
        let generated = try await respond(
            generating: GeneratedSummary.self,
            instructions: Self.instructions(for: request, task: .summary),
            prompt: source + userNotes.text
        )
        var summary = generated.noteSummary(engine: engine)
        // The final request sees only the chapters' notes: its statements take the quotes
        // of the chapters' statements.
        var evidence = EvidencePool(languageCode: request.language.languageCode)
        for chapter in chapters {
            evidence.add(chapter.digest)
        }
        summary.evidence = evidence.evidence(for: summary.quotedStatements)
        var limitations = SummaryLimitations(modelName: engine.displayName)
        limitations.isShortened = notes.isShortened
        limitations.omittedUserNoteLines = userNotes.omitted
        summary.processingNotes = limitations.messages
        try await refineOutlineTitles(of: &summary, language: request.language)
        try await fillTemplateSections(of: &summary, request: request, source: source + userNotes.text)
        progress(1)
        return summary
    }

    private static func promptText(of chapter: TimedDigest, number: Int) -> String {
        let digest = chapter.digest
        var lines = ["Chapter \(number) (\(TimeFormatting.timestamp(chapter.start))–\(TimeFormatting.timestamp(chapter.end))): \(digest.title)"]
        if !digest.overview.isEmpty { lines.append("Summary: \(digest.overview)") }
        lines.append(notesText(keyPoints: digest.keyPoints, decisions: digest.decisions, openQuestions: digest.openQuestions))
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: - Model access

    func respond<Content: Generable & Sendable>(
        generating type: Content.Type,
        instructions: String,
        prompt: String
    ) async throws -> Content {
        try await responder.respond(generating: type, instructions: instructions, prompt: prompt)
    }

    var tokenMeasure: TextChunker.Measure {
        if let customMeasure { return customMeasure }
        guard let counter = responder.tokenCounter else { return TextChunker.estimatedTokens }
        // The model's exact tokenizer where available, a conservative estimate otherwise.
        return { text in
            if let count = await counter(text) { return count }
            return await TextChunker.estimatedTokens(text)
        }
    }
}
