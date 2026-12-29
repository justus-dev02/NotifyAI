//
//  ContextBudgetTests.swift
//  NotifyAITests
//
//  Requests use the context the model really has: a text that fits is summarized in one
//  request, and only longer ones are condensed first.
//

import Foundation
import FoundationModels
@testable import NotifyAICore
@testable import NotifyAIKnowledge
@testable import NotifyAILanguageModels
@testable import NotifyAISummarization
import Synchronization
import Testing

/// Records the prompts of a model with a given context size.
private final class BudgetResponder: LanguageModelResponder {
    let inputTokenBudget: Int
    private let requests = Mutex<[(type: String, prompt: String)]>([])

    init(contextSize: Int) {
        inputTokenBudget = LanguageModelEngine.inputTokenBudget(contextSize: contextSize)
    }

    var recorded: [(type: String, prompt: String)] { requests.withLock { $0 } }

    func prompts(of type: Any.Type) -> [String] {
        recorded.filter { $0.type == String(describing: type) }.map(\.prompt)
    }

    func respond<Content: Generable & Sendable>(generating type: Content.Type, instructions: String, prompt: String) async throws -> Content {
        requests.withLock { $0.append((String(describing: type), prompt)) }
        let content: Any = switch type {
        case is PartialNotes.Type: Scripted.notes(["Modellnotiz."])
        case is GeneratedChapterDigest.Type: Scripted.chapter
        default: Scripted.summary
        }
        return try #require(content as? Content)
    }
}

/// An assistant that only has a budget.
private struct BudgetAssistant: NoteAssistant {
    var sourceTokenBudget: Int

    func plan(question: String, history: [ChatTurn], now: Date) async throws -> AssistantPlan { throw TestError() }
    func answer(question: String, sources: [AssistantSource], history: [ChatTurn], language: TranscriptionLanguage, now: Date) async throws -> AssistantAnswer {
        throw TestError()
    }
    func findings(question: String, in note: AssistantSource, language: TranscriptionLanguage, now: Date) async throws -> NoteFindings { throw TestError() }
    func answerAcrossNotes(
        question: String, notes: [AssistantSource], history: [ChatTurn], language: TranscriptionLanguage, now: Date
    ) async throws -> AssistantAnswer {
        throw TestError()
    }
}

@Suite("Context budget")
struct ContextBudgetTests {
    private let measure = TextChunker.estimatedTokens

    private func chapter(tokens: Int) -> ChapterRequest {
        ChapterRequest(
            number: 1, count: 2, start: 0, end: 600, text: Scripted.transcript(tokens: tokens, topic: "das Budget"),
            context: Scripted.request(""), markedPassages: []
        )
    }

    @Test("The budget follows the context and never falls below that of 4096 tokens", arguments: [
        (0, 1_800), (4_096, 1_800), (8_192, 5_376), (32_768, 26_880),
    ])
    func budget(contextSize: Int, expected: Int) {
        #expect(LanguageModelEngine.inputTokenBudget(contextSize: contextSize) == expected)
        // The response and 900 tokens of instructions and schema still fit.
        if contextSize >= 4_096 {
            #expect(expected + LanguageModelEngine.maximumResponseTokens(contextSize: contextSize) + 900 <= contextSize)
        }
    }

    @Test("Apple's model is asked for its context; excerpts stay small")
    func appleIntelligence() {
        let engine = LanguageModelEngine.appleIntelligence
        // The system may report another size as soon as its model is ready. The budget must match
        // the size reported right before or right after it was read.
        let before = LanguageModelEngine.inputTokenBudget(contextSize: SystemLanguageModel.default.contextSize)
        let budget = engine.inputTokenBudget
        let after = LanguageModelEngine.inputTokenBudget(contextSize: SystemLanguageModel.default.contextSize)
        #expect(budget == before || budget == after)
        #expect(engine.excerptTokenBudget == LanguageModelEngine.minimumInputTokenBudget)
    }

    @Test("A chapter of ten minutes fits into one request with 8192 tokens, not with 4096")
    func chapterInOneRequest() async throws {
        let chapter = chapter(tokens: 3_000)
        let large = BudgetResponder(contextSize: 8_192)
        _ = try await FoundationModelSummarizer(responder: large, measure: measure).digest(chapter)
        #expect(large.recorded.count == 1)
        #expect(large.recorded.first?.prompt.hasPrefix("Transcript of chapter 1 of 2") == true)

        let small = BudgetResponder(contextSize: 4_096)
        _ = try await FoundationModelSummarizer(responder: small, measure: measure).digest(chapter)
        #expect(small.prompts(of: PartialNotes.self).count == 2)
    }

    @Test("The chapters of a long recording are combined without merging their notes first")
    func chaptersAreCombinedAtOnce() async throws {
        let chapters = (0..<12).map { index in
            let digest = ChapterDigest(
                title: "Kapitel \(index)", overview: Scripted.transcript(tokens: 250, topic: "Thema \(index)"), source: .appleIntelligence
            )
            return TimedDigest(start: Double(index) * 600, end: Double(index + 1) * 600, digest: digest)
        }
        let large = BudgetResponder(contextSize: 8_192)
        _ = try await FoundationModelSummarizer(responder: large, measure: measure).combine(chapters, request: Scripted.request("")) { _ in }
        #expect(large.recorded.count == 1)
        #expect(large.recorded.first?.prompt.contains("Chapter 12 (") == true)

        let small = BudgetResponder(contextSize: 4_096)
        _ = try await FoundationModelSummarizer(responder: small, measure: measure).combine(chapters, request: Scripted.request("")) { _ in }
        #expect(!small.prompts(of: PartialNotes.self).isEmpty)
    }

    @Test("A long text of a single note is condensed first, whatever the context")
    func rawTextIsCondensed() async throws {
        let responder = BudgetResponder(contextSize: 8_192)
        let text = Scripted.transcript(tokens: 3_000, topic: "das Budget")
        _ = try await FoundationModelSummarizer(responder: responder, measure: measure).summarize(Scripted.request(text)) { _ in }
        #expect(responder.prompts(of: PartialNotes.self).count == 2)
    }

    @Test("Longer texts are still condensed in small excerpts, whatever the context")
    func excerptsStaySmall() async throws {
        let responder = BudgetResponder(contextSize: 8_192)
        let text = Scripted.transcript(tokens: 9_000, topic: "das Budget")
        _ = try await FoundationModelSummarizer(responder: responder, measure: measure).summarize(Scripted.request(text)) { _ in }
        let excerpts = responder.prompts(of: PartialNotes.self)
        #expect(excerpts.count >= 5)
        for excerpt in excerpts {
            // The header of an excerpt adds a few tokens.
            #expect(await measure(excerpt) <= LanguageModelEngine.minimumInputTokenBudget + 20)
        }
        for request in responder.recorded {
            #expect(await measure(request.prompt) <= responder.inputTokenBudget + 20)
        }
    }

    @Test("Answers across notes read more of every note with a larger context")
    @MainActor
    func crossNoteContext() {
        let small = CrossNoteAnswering(assistant: BudgetAssistant(sourceTokenBudget: 2_000), language: .german)
        #expect(small.sourceCharacters == 6_000)
        #expect(small.noteContextCharacters == 4_500)
        let large = CrossNoteAnswering(assistant: BudgetAssistant(sourceTokenBudget: 5_376), language: .german)
        #expect(large.sourceCharacters == 16_128)
        #expect(large.noteContextCharacters == 12_096)
    }
}
