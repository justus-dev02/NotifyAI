//
//  GeneratedOutput.swift
//  NotifyAISummarization
//

import Foundation
import FoundationModels
import NotifyAICore
import NotifyAISupport

// The structured output the on-device model produces (`@Generable`) and its conversion
// into the app's summary types.

@Generable(description: "Structured notes about part of a text")
struct PartialNotes {
    @Guide(description: "Important facts and statements", .maximumCount(8))
    var keyPoints: [GeneratedStatement]

    @Guide(description: "Decisions that were explicitly made; empty if none were made", .maximumCount(6))
    var decisions: [GeneratedStatement]

    @Guide(description: "Tasks a person explicitly committed to or was asked to do; empty if there are none", .maximumCount(8))
    var actionItems: [GeneratedActionItem]

    @Guide(description: "Questions or problems that were explicitly left open; empty if there are none", .maximumCount(5))
    var openQuestions: [GeneratedStatement]

    /// Compact text representation used as input for the next reduce step. Quotes of
    /// statements stay out of it to save the model's context; `EvidencePool` keeps them.
    var promptText: String {
        FoundationModelSummarizer.notesText(
            keyPoints: keyPoints.texts,
            decisions: decisions.texts,
            actionItems: actionItems.compactMap(\.actionItem),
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

@Generable(description: "A concrete action a person explicitly committed to or was asked to do")
struct GeneratedActionItem {
    // The quote comes first: the model finds the place before it phrases the task.
    @Guide(description: "The sentence of the text in which the task was agreed, copied word for word")
    var quote: String

    @Guide(description: "The task as a self-contained instruction that starts with a verb and names the object, e.g. \"Send the revised offer to Ms. Berger\"; never just \"Do it\" or \"Discuss next steps\"")
    var task: String

    @Guide(description: "Who will do it: the name or the speaker label at the start of the line, as written in the text; an empty string if nobody was named")
    var owner: String

    @Guide(description: "The deadline as it was said; an empty string if no deadline was mentioned")
    var due: String

    /// The task with empty fields removed; `nil` without a task.
    var actionItem: ActionItem? {
        let task = task.cleaned
        guard !task.isEmpty else { return nil }
        return ActionItem(task: task, owner: owner.cleaned.nilIfEmpty, due: due.cleaned.nilIfEmpty, evidence: quote.cleaned.nilIfEmpty)
    }
}

@Generable(description: "A topic that was discussed")
struct GeneratedTopic {
    @Guide(description: "A short topic title of at most five words")
    var title: String

    @Guide(description: "What was said about the topic", .maximumCount(4))
    var points: [String]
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

    @Guide(description: "Tasks a person explicitly committed to or was asked to do in this chapter; empty if there are none", .maximumCount(6))
    var actionItems: [GeneratedActionItem]

    @Guide(description: "Questions or problems explicitly left open in this chapter; empty if there are none", .maximumCount(3))
    var openQuestions: [GeneratedStatement]

    func chapterDigest() -> ChapterDigest {
        ChapterDigest(
            title: title.cleaned,
            overview: overview.cleaned,
            keyPoints: keyPoints.texts,
            decisions: decisions.texts,
            actionItems: actionItems.compactMap(\.actionItem),
            openQuestions: openQuestions.texts,
            source: .appleIntelligence,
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

    @Guide(description: "The most important points", .maximumCount(7))
    var keyPoints: [GeneratedStatement]

    @Guide(description: "Decisions that were explicitly made; empty if none were made", .maximumCount(6))
    var decisions: [GeneratedStatement]

    @Guide(description: "Tasks a person explicitly committed to or was asked to do; empty if there are none", .maximumCount(10))
    var actionItems: [GeneratedActionItem]

    @Guide(description: "Questions or problems that were explicitly left open; empty if there are none", .maximumCount(5))
    var openQuestions: [GeneratedStatement]

    @Guide(description: "The main topics in the order they came up", .maximumCount(5))
    var topics: [GeneratedTopic]

    @Guide(description: "One to three keywords that identify this content, e.g. the main subject, project, product or customer. Each one to three words, no dates, no generic words like meeting or discussion", .maximumCount(3))
    var keywords: [String]

    func noteSummary() -> NoteSummary {
        NoteSummary(
            suggestedTitle: title.cleaned.nilIfEmpty,
            overview: overview.cleaned,
            keyPoints: keyPoints.texts,
            decisions: decisions.texts,
            actionItems: actionItems.compactMap(\.actionItem),
            openQuestions: openQuestions.texts,
            topics: topics.compactMap { topic in
                let title = topic.title.cleaned
                guard !title.isEmpty else { return nil }
                return SummaryTopic(title: title, points: topic.points.cleaned)
            },
            source: .appleIntelligence,
            keywords: keywords.cleaned,
            evidence: (keyPoints + decisions + openQuestions).evidence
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
