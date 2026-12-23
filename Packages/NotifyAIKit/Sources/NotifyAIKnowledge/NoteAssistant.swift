//
//  NoteAssistant.swift
//  NotifyAIKnowledge
//

import Foundation
import FoundationModels
import NotifyAICore
import NotifyAILanguageModels
import NotifyAIPersistence
import NotifyAISupport

/// A numbered excerpt the answer may use; for answers across notes, everything one note
/// contributes.
package struct AssistantSource: Sendable {
    let number: Int
    let noteTitle: String
    let noteDate: Date
    /// The user's labels of the note ("Samsung"): its context.
    let labels: [String]
    let start: TimeInterval?
    let text: String
}

/// A previous question and answer, for follow-up questions ("Und was hat sie dazu gesagt?").
package struct ChatTurn: Sendable {
    let question: String
    let answer: String
}

/// The language model's reading of a question.
package struct AssistantPlan: Sendable, Equatable {
    var searchQuery: String
    var relatedTerms: [String]
    var persons: [String]
    var timeframe: Timeframe
    var wantsList: Bool
    /// The answer is likely spread over several notes.
    var spansNotes = false
}

package struct AssistantAnswer: Sendable, Equatable {
    var text: String
    var citedSources: [Int]
    var isAnswerFound: Bool
}

/// What one note says about a question, for an answer across several notes.
package struct NoteFindings: Sendable, Equatable {
    var points: [String]
    var isRelevant: Bool
}

/// Understands questions and writes answers grounded in the user's notes.
package protocol NoteAssistant: Sendable {
    /// Tokens for the sources of one answer; depends on the context of the model that answers.
    var sourceTokenBudget: Int { get }
    func plan(question: String, history: [ChatTurn], now: Date) async throws -> AssistantPlan
    func answer(
        question: String,
        sources: [AssistantSource],
        history: [ChatTurn],
        language: TranscriptionLanguage,
        now: Date
    ) async throws -> AssistantAnswer
    /// Extracts what one note says about the question (the map step of `CrossNoteAnswering`).
    func findings(question: String, in note: AssistantSource, language: TranscriptionLanguage, now: Date) async throws -> NoteFindings
    /// Combines the findings of several notes, one numbered source per note, oldest first.
    func answerAcrossNotes(
        question: String,
        notes: [AssistantSource],
        history: [ChatTurn],
        language: TranscriptionLanguage,
        now: Date
    ) async throws -> AssistantAnswer
}

extension NoteAssistant {
    /// What a context of 4096 tokens leaves next to instructions, question, history and answer.
    package var sourceTokenBudget: Int { NoteQuestionAnswering.minimumSourceTokenBudget }
}

/// Uses the language model the user chose: Apple's on-device foundation model or a
/// downloaded model (`LanguageModelProvider`).
///
/// Both steps use guided generation (`@Generable`), so the output always has the expected
/// structure. The model never computes dates: it only names a time frame, which the app
/// converts with the calendar. Answers may only use the numbered sources and must cite
/// them; citations that do not refer to a source are removed. Answers across notes first
/// extract per note what it says, then combine the findings with the same rules.
package struct FoundationModelNoteAssistant: NoteAssistant {
    /// The model the user chose; `nil` (tests) uses Apple's model.
    private let provider: LanguageModelProvider?

    package init(provider: LanguageModelProvider? = nil) {
        self.provider = provider
    }

    package var sourceTokenBudget: Int {
        max(NoteQuestionAnswering.minimumSourceTokenBudget, (provider?.engine ?? .appleIntelligence).inputTokenBudget)
    }

    /// One request in a fresh session of the chosen model.
    private func respond<Content: Generable & Sendable>(
        instructions: String,
        prompt: String,
        generating type: Content.Type,
        options: GenerationOptions
    ) async throws -> Content {
        guard let provider else {
            return try await LanguageModelSession(instructions: instructions).respond(to: prompt, generating: type, options: options).content
        }
        return try await provider.respond(instructions: instructions) { session in
            try await session.respond(to: prompt, generating: type, options: options).content
        }
    }

    package func plan(question: String, history: [ChatTurn], now: Date) async throws -> AssistantPlan {
        let instructions = """
        You prepare a search in the user's personal notes (transcripts of conversations, meetings \
        and lectures, and imported documents). Today is \(Self.dateText(now)).
        Extract what to search for. Keep the language of the question. Do not answer the question.
        """
        var prompt = ""
        if !history.isEmpty {
            prompt += "Previous conversation:\n\(Self.historyText(history))\n\n"
        }
        prompt += "Question: \(question)"
        let generated = try await respond(
            instructions: instructions,
            prompt: prompt,
            generating: GeneratedSearchPlan.self,
            options: GenerationOptions(temperature: 0.1, maximumResponseTokens: 300)
        )
        return AssistantPlan(
            searchQuery: generated.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines),
            relatedTerms: generated.relatedTerms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            persons: generated.persons
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !TextAnalysis.isSpeakerLabel($0) },
            timeframe: Timeframe(rawValue: generated.timeframe) ?? .none,
            wantsList: generated.wantsList,
            spansNotes: generated.spansNotes
        )
    }

    package func answer(
        question: String,
        sources: [AssistantSource],
        history: [ChatTurn],
        language: TranscriptionLanguage,
        now: Date
    ) async throws -> AssistantAnswer {
        let instructions = """
        You are the assistant of the note app NotifyAI. You answer questions about the user's own notes: \
        transcripts of conversations, meetings and lectures, and imported documents. Today is \(Self.dateText(now)).
        Rules:
        - Use only the numbered sources. Never add outside knowledge and never guess.
        - Put the source number after every statement, for example [2] or [1][3].
        - In transcripts, "\(SpeakerLabels.user)" is the user. Address the user directly and informally \
        (German: "du"). Other labels are people in the conversation.
        - Labels name the context of a note, such as the company, project or course the user gave it.
        - Every source has the date of its note. Relative dates in a source ("Freitag", "next week") refer to \
        that date; state the actual date when it matters.
        - Be concrete: names, numbers, amounts, dates and deadlines.
        - If the sources do not contain the answer, set answerFound to false and say so in one sentence.
        - Keep it short: one to five sentences, or a short list with "- " when there are several items.
        - Write in \(Self.languageName(language)).
        """

        let prompt = Self.historySection(history) + "Sources:\n" + sources.map(Self.sourceText).joined() + "Question: \(question)"
        let content = try await respond(
            instructions: instructions,
            prompt: prompt,
            generating: GeneratedAnswer.self,
            options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 700)
        )
        return Self.validated(
            answer: content.answer,
            usedSources: content.usedSources,
            answerFound: content.answerFound,
            sourceCount: sources.count
        )
    }

    package func findings(question: String, in note: AssistantSource, language: TranscriptionLanguage, now: Date) async throws -> NoteFindings {
        let instructions = """
        You read one of the user's notes: a transcript of a conversation, meeting or lecture, or an imported \
        document. Extract what it says about a question. Another step combines the findings of several notes. \
        Today is \(Self.dateText(now)).
        Rules:
        - Use only the note. Never add outside knowledge and never guess.
        - Every point is one self-contained statement with the names, numbers, amounts, dates and deadlines it needs, \
        so it can be understood without the note.
        - In transcripts, "\(SpeakerLabels.user)" is the user. Other labels are people in the conversation.
        - Relative dates in the note ("Freitag", "next week") refer to the note's date; state the actual date.
        - If the note says nothing about the question, set relevant to false and leave the points empty.
        - Write in \(Self.languageName(language)).
        """
        let content = try await respond(
            instructions: instructions,
            prompt: Self.sourceText(note) + "Question: \(question)",
            generating: GeneratedNoteFindings.self,
            options: GenerationOptions(temperature: 0.1, maximumResponseTokens: 400)
        )
        let points = content.points.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return NoteFindings(points: points, isRelevant: content.relevant && !points.isEmpty)
    }

    package func answerAcrossNotes(
        question: String,
        notes: [AssistantSource],
        history: [ChatTurn],
        language: TranscriptionLanguage,
        now: Date
    ) async throws -> AssistantAnswer {
        let instructions = """
        You are the assistant of the note app NotifyAI. You answer questions about the user's own notes: \
        transcripts of conversations, meetings and lectures, and imported documents. Today is \(Self.dateText(now)).
        Every numbered source is one note, oldest first, with what it says about the question.
        Rules:
        - Use only the numbered sources. Never add outside knowledge and never guess.
        - Combine the notes into one answer. Put the number of every note a statement comes from after it, \
        for example [2] or [1][3]. Name the same item only once, citing all notes that mention it.
        - If something changed between notes, say so with the dates; the most recent note states the current status.
        - In transcripts, "\(SpeakerLabels.user)" is the user. Address the user directly and informally \
        (German: "du"). Other labels are people in the conversation.
        - Labels name the context of a note, such as the company, project or course the user gave it.
        - Be concrete: names, numbers, amounts, dates and deadlines.
        - If the sources do not contain the answer, set answerFound to false and say so in one sentence.
        - Keep it concise: a few sentences, or a list with "- " of at most ten items.
        - Write in \(Self.languageName(language)).
        """

        let prompt = Self.historySection(history) + "Notes:\n" + notes.map(Self.sourceText).joined() + "Question: \(question)"
        let content = try await respond(
            instructions: instructions,
            prompt: prompt,
            generating: GeneratedAnswer.self,
            options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 800)
        )
        return Self.validated(
            answer: content.answer,
            usedSources: content.usedSources,
            answerFound: content.answerFound,
            sourceCount: notes.count
        )
    }

    /// Removes citations of sources that do not exist and collects the cited numbers,
    /// in the order they appear in the text.
    static func validated(answer: String, usedSources: [Int], answerFound: Bool, sourceCount: Int) -> AssistantAnswer {
        let validRange = 1...max(sourceCount, 1)
        var text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        var cited: [Int] = []
        for match in text.matches(of: /\[(\d+)\]/).reversed() {
            if sourceCount > 0, let number = Int(match.1), validRange.contains(number) {
                cited.insert(number, at: 0)
            } else {
                text.removeSubrange(match.range)
            }
        }
        // Tidy the gaps removed citations leave ("Oktober ." → "Oktober.").
        text = text.replacing(/\ +([.,;:!?])/) { String($0.1) }
        text = text.replacing(/\ {2,}/, with: " ")
        var seen = Set<Int>()
        let valid = (cited + usedSources.filter { sourceCount > 0 && validRange.contains($0) }).filter { seen.insert($0).inserted }
        return AssistantAnswer(text: text, citedSources: valid, isAnswerFound: answerFound)
    }

    // MARK: Helpers

    private static func dateText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .complete, time: .shortened).locale(Locale(identifier: "en_US")))
    }

    private static func languageName(_ language: TranscriptionLanguage) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: language.languageCode) ?? "German"
    }

    /// A numbered source with its note, date, labels and position.
    private static func sourceText(_ source: AssistantSource) -> String {
        var header = "[\(source.number)] Note \"\(source.noteTitle)\" from \(dateText(source.noteDate))"
        if !source.labels.isEmpty {
            header += " (labels: \(source.labels.joined(separator: ", ")))"
        }
        if let start = source.start {
            header += ", at minute \(TimeFormatting.timestamp(start))"
        }
        return "\(header):\n\(source.text)\n\n"
    }

    private static func historySection(_ history: [ChatTurn]) -> String {
        history.isEmpty ? "" : "Previous conversation:\n\(historyText(history))\n\n"
    }

    private static func historyText(_ history: [ChatTurn]) -> String {
        history.suffix(3).map { turn in
            "Q: \(turn.question)\nA: \(String(turn.answer.prefix(400)))"
        }.joined(separator: "\n")
    }
}

// MARK: - Structured output

@Generable(description: "How to search the user's notes for a question")
struct GeneratedSearchPlan {
    @Guide(description: "The essential content words of the question as a short search query, in the language of the question. Leave out time expressions, the names of people and filler words. Replace pronouns with what they refer to in the previous conversation.")
    var searchQuery: String

    @Guide(description: "Synonyms or closely related terms that could appear in the notes instead of the words in the question", .maximumCount(5))
    var relatedTerms: [String]

    @Guide(description: "People the question is about, as written in the question or the previous conversation. Empty if no person is mentioned.", .maximumCount(3))
    var persons: [String]

    @Guide(
        description: "The time frame the question refers to",
        .anyOf(["none", "today", "yesterday", "thisWeek", "lastWeek", "thisMonth", "lastMonth", "thisYear", "lastYear"])
    )
    var timeframe: String

    @Guide(description: "True only if the user asks for a list of notes or recordings, not for information from them")
    var wantsList: Bool

    @Guide(description: "True if the answer is likely spread over several notes: everything decided or agreed so far, open tasks across meetings, how something developed or changed over time, or a comparison of meetings. False if one fact answers the question.")
    var spansNotes: Bool
}

@Generable(description: "An answer that is based only on the numbered sources")
struct GeneratedAnswer {
    @Guide(description: "The answer with source numbers in square brackets after each statement")
    var answer: String

    @Guide(description: "Numbers of the sources the answer relies on", .maximumCount(8))
    var usedSources: [Int]

    @Guide(description: "False if the sources do not contain the information needed to answer the question")
    var answerFound: Bool
}

@Generable(description: "What one note says about a question")
struct GeneratedNoteFindings {
    @Guide(description: "False if the note says nothing about the question")
    var relevant: Bool

    @Guide(description: "Self-contained statements from the note that answer the question, with names, numbers and dates", .maximumCount(5))
    var points: [String]
}
