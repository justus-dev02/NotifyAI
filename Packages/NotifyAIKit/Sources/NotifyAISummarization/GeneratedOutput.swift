//
//  GeneratedOutput.swift
//  NotifyAISummarization
//

import Foundation
import FoundationModels
import NotifyAICore
import NotifyAILanguageModels
import NotifyAISupport

// The structured output the on-device model produces (`@Generable`) and its conversion
// into the app's summary types.

@Generable(description: "Structured notes about part of a text")
struct PartialNotes {
    @Guide(description: "Important facts and statements", .maximumCount(8))
    var keyPoints: [GeneratedStatement]

    @Guide(description: "Decisions that were explicitly made; empty if none were made", .maximumCount(6))
    var decisions: [GeneratedStatement]

    @Guide(description: "Questions or problems that were explicitly left open; empty if there are none", .maximumCount(5))
    var openQuestions: [GeneratedStatement]

    /// Compact text representation used as input for the next reduce step. Quotes of
    /// statements stay out of it to save the model's context; `EvidencePool` keeps them.
    var promptText: String {
        FoundationModelSummarizer.notesText(
            keyPoints: keyPoints.texts,
            decisions: decisions.texts,
            openQuestions: openQuestions.texts
        )
    }

    /// Every statement with its quote.
    var evidence: [String: String] {
        (keyPoints + decisions + openQuestions).evidence
    }
}

@Generable(description: "A statement of the text together with the words it rests on")
struct GeneratedStatement {
    // The quote comes first: the model finds the place before it phrases the statement.
    @Guide(description: "The words of the text the statement rests on, copied word for word, at most 15 words; an empty string if you only received notes about the text")
    var quote: String

    @Guide(description: "The statement itself as one short sentence")
    var text: String
}

@Generable(description: "One part of the content, in the order the parts came up")
struct GeneratedOutlineItem {
    // The quote comes first: the model finds the place before it describes it.
    @Guide(description: "Words of the text where this part starts or that carry it, copied word for word, at most 15 words; an empty string if you only received notes about the text")
    var quote: String

    @Guide(description: "A specific title of two to five words naming what this part is about")
    var title: String

    @Guide(description: "One sentence with the concrete content or outcome of this part: names, numbers, what was agreed or left open")
    var text: String
}

@Generable(description: "The condensed content of one chapter of a long recording")
struct GeneratedChapterDigest {
    @Guide(description: "A specific chapter title of at most six words naming its main subject")
    var title: String

    @Guide(description: "One or two sentences on what this chapter is about and its outcome")
    var overview: String

    @Guide(description: "The most important points of this chapter", .maximumCount(5))
    var keyPoints: [GeneratedStatement]

    @Guide(description: "Decisions that were explicitly made in this chapter; empty if none were made", .maximumCount(4))
    var decisions: [GeneratedStatement]

    @Guide(description: "Questions or problems explicitly left open in this chapter; empty if there are none", .maximumCount(3))
    var openQuestions: [GeneratedStatement]

    func chapterDigest(engine: LanguageModelEngine) -> ChapterDigest {
        ChapterDigest(
            title: title.cleaned,
            overview: overview.cleaned,
            keyPoints: keyPoints.texts,
            decisions: decisions.texts,
            openQuestions: openQuestions.texts,
            source: engine.summarySource,
            evidence: (keyPoints + decisions + openQuestions).evidence
        )
    }
}

@Generable(description: "Summary of a conversation or document")
struct GeneratedSummary {
    @Guide(description: "A specific title of at most seven words")
    var title: String

    @Guide(description: "Two to four sentences describing what the content is about and its outcome")
    var overview: String

    @Guide(description: "The course of the content: its main parts in chronological order, two to six, each a distinct subject. A short text has two or three", .maximumCount(6))
    var outline: [GeneratedOutlineItem]

    @Guide(description: "One to three keywords that identify this content, e.g. the main subject, project, product or customer. Each one to three words, no dates, no generic words like meeting or discussion", .maximumCount(3))
    var keywords: [String]

    func noteSummary(engine: LanguageModelEngine) -> NoteSummary {
        var evidence: [String: String] = [:]
        let items = outline.compactMap { item -> SummaryOutlineItem? in
            let title = item.title.cleaned
            let text = item.text.cleaned
            guard !title.isEmpty || !text.isEmpty else { return nil }
            let quote = item.quote.cleaned
            if !text.isEmpty, !quote.isEmpty { evidence[text] = quote }
            return SummaryOutlineItem(title: title.isEmpty ? text : title, text: text)
        }
        return NoteSummary(
            suggestedTitle: title.cleaned.nilIfEmpty,
            overview: overview.cleaned,
            outline: items,
            source: engine.summarySource,
            modelName: engine.modelName,
            keywords: keywords.cleaned,
            evidence: evidence
        )
    }
}

extension [GeneratedStatement] {
    /// The statements without empty ones.
    var texts: [String] { map(\.text).cleaned }

    /// The quote of every statement that has one, by statement text.
    var evidence: [String: String] {
        var evidence: [String: String] = [:]
        for statement in self {
            let text = statement.text.cleaned
            let quote = statement.quote.cleaned
            guard !text.isEmpty, !quote.isEmpty else { continue }
            evidence[text] = quote
        }
        return evidence
    }
}

private extension String {
    var cleaned: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private extension [String] {
    var cleaned: [String] { map(\.cleaned).filter { !$0.isEmpty } }
}
