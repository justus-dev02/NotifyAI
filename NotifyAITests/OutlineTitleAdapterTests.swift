//
//  OutlineTitleAdapterTests.swift
//  NotifyAITests
//
//  The LoRA adapter that names the parts of the outline ("Verlauf"): the request format the
//  adapter was trained on (shared with ml/ by OutlineTitlePrompt.json), reading its answers,
//  how the summary uses them, and (with the fixture folder of LocalLanguageModelTests and the
//  adapter in the build) Qwen3 4B answering with the adapter.
//

import Foundation
import FoundationModels
@testable import NotifyAICore
@testable import NotifyAILanguageModels
@testable import NotifyAISummarization
import Synchronization
import Testing

/// `NotifyAITests/OutlineTitlePrompt.json`, which ml/outline_titles.py reads too.
private struct PromptSpecification: Decodable {
    struct ExamplePart: Decodable {
        let summary: String
        let quote: String
    }

    struct Example: Decodable {
        let language: String
        let parts: [ExamplePart]
        let prompt: String
        let response: String
        let titles: [String]
    }

    let instructions: String
    let maximumSummaryLength: Int
    let maximumQuoteLength: Int
    let example: Example

    static func load() throws -> Self {
        let url = try #require(Bundle(for: PromptBundleMarker.self).url(forResource: "OutlineTitlePrompt", withExtension: "json"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    var parts: [OutlineTitlePrompt.Part] {
        example.parts.map { OutlineTitlePrompt.Part(summary: $0.summary, quote: $0.quote) }
    }
}

/// Locates the test bundle.
private final class PromptBundleMarker {}

@Suite("Outline titles with the adapter")
struct OutlineTitleAdapterTests {
    @Test("The app sends exactly the request the adapter was trained on")
    func promptMatchesTraining() throws {
        let specification = try PromptSpecification.load()
        // A difference here needs a new adapter: ml/train_title_adapter.py.
        #expect(OutlineTitlePrompt.instructions == specification.instructions)
        #expect(OutlineTitlePrompt.maximumSummaryLength == specification.maximumSummaryLength)
        #expect(OutlineTitlePrompt.maximumQuoteLength == specification.maximumQuoteLength)
        #expect(OutlineTitlePrompt.prompt(parts: specification.parts, languageCode: specification.example.language) == specification.example.prompt)
        #expect(OutlineTitlePrompt.titles(from: specification.example.response, count: 3) == specification.example.titles)
    }

    @Test("An answer is used only if every part gets one usable, distinct title")
    func incompleteAnswersAreRejected() {
        #expect(OutlineTitlePrompt.titles(from: "1. Budget\n2. Starttermin", count: 2) == ["Budget", "Starttermin"])
        // A part is missing.
        #expect(OutlineTitlePrompt.titles(from: "1. Budget", count: 2) == nil)
        // Twice the same title.
        #expect(OutlineTitlePrompt.titles(from: "1. Budget\n2. budget", count: 2) == nil)
        // A sentence, not a title.
        #expect(OutlineTitlePrompt.titles(
            from: "1. Budget\n2. Das Team spricht lange über den Starttermin der Kampagne im Herbst",
            count: 2
        ) == nil)
        // Lines that are not numbered are ignored, numbers beyond the parts too.
        #expect(OutlineTitlePrompt.titles(from: "Titel:\n1. Budget\n2. Starttermin\n3. Extra", count: 2) == ["Budget", "Starttermin"])
        #expect(OutlineTitlePrompt.titles(from: "", count: 0) == nil)
    }

    @Test("Summaries take the adapter's titles; the rest of the summary stays")
    func summaryUsesAdapterTitles() async throws {
        let responder = AdapterResponder(answer: "1. Relaunch für Kunde Berger\n2. Budget von 18.000 Euro")
        let summary = try await Self.summarize(with: responder)
        #expect(summary.outline.map(\.title) == ["Relaunch für Kunde Berger", "Budget von 18.000 Euro"])
        #expect(summary.outline.map(\.text) == ["Der Kunde wünscht einen Relaunch.", "Das Budget liegt bei 18.000 Euro."])
        // The adapter saw the summary's sentences and quotes, in German.
        let prompt = try #require(responder.prompts.first)
        #expect(prompt.hasPrefix("Language: German"))
        #expect(prompt.contains("Summary: Der Kunde wünscht einen Relaunch."))
        #expect(prompt.contains("Quote: \"Das Budget liegt bei 18.000 Euro.\""))
    }

    @Test("Without an adapter, or with an unusable answer, the summary keeps its titles")
    func unusableAnswersKeepTitles() async throws {
        for answer in [nil, "1. Relaunch", "Ich kann das nicht."] {
            let summary = try await Self.summarize(with: AdapterResponder(answer: answer))
            #expect(summary.outline.map(\.title) == ["Relaunch", "Budget"])
        }
    }

    @Test("An adapter that fails leaves the titles, but waiting for the foreground ends the work")
    func failuresOfTheAdapter() async throws {
        let failing = AdapterResponder(answer: nil, error: TestError())
        let summary = try await Self.summarize(with: failing)
        #expect(summary.outline.map(\.title) == ["Relaunch", "Budget"])

        let background = AdapterResponder(answer: nil, error: LocalModelError.requiresForeground)
        await #expect(throws: LocalModelError.requiresForeground) {
            _ = try await Self.summarize(with: background)
        }
    }

    @Test("The adapter belongs to Qwen3 4B and no other model")
    func adapterFitsItsModel() throws {
        let adapter = LanguageModelAdapter.outlineTitles
        #expect(LocalLanguageModel.model(id: adapter.baseModelID) != nil)
        #expect(adapter.fits(.local(try #require(LocalLanguageModel.model(id: "qwen3-4b")))))
        #expect(!adapter.fits(.local(try #require(LocalLanguageModel.model(id: "qwen3-8b")))))
        #expect(!adapter.fits(.appleIntelligence))
    }

    // No adapter is bundled yet: the last one was not better than Qwen3 4B (ml/README.md).
    @Test(
        "A bundled adapter is in the format MLX reads",
        .enabled(if: LanguageModelAdapter.outlineTitles.directory != nil)
    )
    func adapterIsBundled() throws {
        let directory = try #require(LanguageModelAdapter.outlineTitles.directory)
        let data = try Data(contentsOf: directory.appending(component: "adapter_config.json"))
        let configuration = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(configuration["fine_tune_type"] as? String == "lora")
        #expect((configuration["num_layers"] as? Int ?? 0) > 0)
        #expect(configuration["lora_parameters"] is [String: Any])
    }

    private static func summarize(with responder: AdapterResponder) async throws -> NoteSummary {
        let summarizer = FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens)
        return try await summarizer.summarize(Scripted.request("Der Kunde wünscht einen Relaunch der Website. Das Budget liegt bei 18.000 Euro.")) { _ in }
    }
}

/// Answers the summary with two outline parts and the title request with `answer`.
private final class AdapterResponder: LanguageModelResponder {
    private let answer: String?
    private let error: (any Error)?
    private let requests = Mutex<[String]>([])

    init(answer: String?, error: (any Error)? = nil) {
        self.answer = answer
        self.error = error
    }

    var prompts: [String] { requests.withLock { $0 } }

    func respond<Content: Generable>(generating type: Content.Type, instructions: String, prompt: String) async throws -> Content {
        let summary = GeneratedSummary(
            title: "Relaunch Berger",
            overview: "Der Kunde wünscht einen Relaunch der Website mit einem Budget von 18.000 Euro.",
            outline: [
                GeneratedOutlineItem(quote: "Der Kunde wünscht einen Relaunch der Website.", title: "Relaunch", text: "Der Kunde wünscht einen Relaunch."),
                GeneratedOutlineItem(quote: "Das Budget liegt bei 18.000 Euro.", title: "Budget", text: "Das Budget liegt bei 18.000 Euro."),
            ],
            keywords: ["Relaunch"]
        )
        guard let content = summary as? Content else { throw TestError() }
        return content
    }

    func respond(with adapter: LanguageModelAdapter, instructions: String, prompt: String) async throws -> String? {
        requests.withLock { $0.append(prompt) }
        if let error { throw error }
        return answer
    }
}

@Suite(
    "Outline title adapter (real model)",
    .serialized,
    .enabled(if: LanguageModelFixtures.isEnabled && LocalLanguageModel.isSupportedOnThisSystem
        && LanguageModelAdapter.outlineTitles.directory != nil)
)
struct OutlineTitleAdapterIntegrationTests {
    @Test("Qwen3 4B with the adapter names every part, while sharing the base model's weights")
    func adapterNamesParts() async throws {
        let provider = try await LanguageModelFixtures.installedProvider(modelID: LanguageModelAdapter.outlineTitles.baseModelID)
        let specification = try PromptSpecification.load()
        let clock = ContinuousClock()
        let start = clock.now
        let response = try await provider.respond(
            with: .outlineTitles,
            instructions: OutlineTitlePrompt.instructions,
            prompt: OutlineTitlePrompt.prompt(parts: specification.parts, languageCode: specification.example.language)
        )
        let elapsed = clock.now - start
        let text = try #require(response)
        Attachment.record("\(elapsed)\n\(text)", named: "outline-titles.txt")
        let titles = try #require(OutlineTitlePrompt.titles(from: text, count: specification.parts.count))
        #expect(titles.count == 3)

        // The base model still answers without the adapter afterwards.
        let plain = try await provider.respond(instructions: "Answer with one word.") { session in
            try await session.respond(to: "What is the capital of France?").content
        }
        #expect(plain.localizedCaseInsensitiveContains("Paris"))
        await LanguageModelProvider.releaseMemory()
    }
}
