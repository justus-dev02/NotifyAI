//
//  LanguageModelResponder.swift
//  NotifyAISummarization
//

import Foundation
import FoundationModels
import NotifyAILanguageModels
import NotifyAISupport

/// Sends one structured request to a language model.
protocol LanguageModelResponder: Sendable {
    /// The model the requests go to: its input budget, how summaries are labelled.
    var engine: LanguageModelEngine { get }
    /// Tokens of text one request may carry (`LanguageModelEngine.inputTokenBudget`).
    var inputTokenBudget: Int { get }
    /// Tokens of raw text one request condenses, except for a chapter (`LanguageModelEngine.excerptTokenBudget`).
    var excerptTokenBudget: Int { get }
    /// Exact token counts where the model offers them; `nil` means estimate.
    var tokenCounter: (@Sendable (String) async -> Int?)? { get }

    func respond<Content: Generable & Sendable>(generating type: Content.Type, instructions: String, prompt: String) async throws -> Content

    /// Fills one list of short points per heading. The output schema has exactly these
    /// headings, so the model can neither rename nor skip one.
    /// - Returns: The points per heading, in the order of `headings`.
    func respondSections(headings: [String], instructions: String, prompt: String) async throws -> [[String]]

    /// Answers a plain-text request with `adapter`, or returns `nil` when the chosen model
    /// has no such adapter (`LanguageModelProvider.respond(with:instructions:prompt:)`).
    func respond(with adapter: LanguageModelAdapter, instructions: String, prompt: String) async throws -> String?
}

extension LanguageModelResponder {
    /// Test doubles stand in for Apple's model and estimate tokens.
    var engine: LanguageModelEngine { .appleIntelligence }
    /// The smallest budget, so tests do not depend on the model of the Mac they run on.
    var inputTokenBudget: Int { LanguageModelEngine.minimumInputTokenBudget }
    var excerptTokenBudget: Int { min(inputTokenBudget, LanguageModelEngine.minimumInputTokenBudget) }
    var tokenCounter: (@Sendable (String) async -> Int?)? { nil }

    /// Responders that only answer typed requests (test doubles) have no sections.
    func respondSections(headings: [String], instructions: String, prompt: String) async throws -> [[String]] {
        throw SummarizationError.sectionsUnsupported
    }

    /// Test doubles have no adapters.
    func respond(with adapter: LanguageModelAdapter, instructions: String, prompt: String) async throws -> String? {
        nil
    }
}

/// The model the user chose (`LanguageModelProvider`): Apple Intelligence or a downloaded
/// model. Without a provider (tests), Apple's model.
struct SystemLanguageModelResponder: LanguageModelResponder {
    var provider: LanguageModelProvider?

    init(provider: LanguageModelProvider? = nil) {
        self.provider = provider
    }

    var engine: LanguageModelEngine { provider?.engine ?? .appleIntelligence }
    var inputTokenBudget: Int { engine.inputTokenBudget }
    var excerptTokenBudget: Int { engine.excerptTokenBudget }

    var tokenCounter: (@Sendable (String) async -> Int?)? {
        if let provider { return provider.tokenCounter }
        if #available(iOS 26.4, macOS 26.4, *) {
            return { text in try? await SystemLanguageModel.default.tokenCount(for: text) }
        }
        return nil
    }

    func respond<Content: Generable & Sendable>(generating type: Content.Type, instructions: String, prompt: String) async throws -> Content {
        let maximumResponseTokens = engine.maximumResponseTokens
        return try await withSession(instructions: instructions) { session in
            // Low temperature: summaries should reproduce the content, not vary it.
            let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: maximumResponseTokens)
            return try await session.respond(to: prompt, generating: type, options: options).content
        }
    }

    /// A fresh session per request: the transcript must not accumulate in the context.
    private func withSession<Result: Sendable>(
        instructions: String,
        _ body: @escaping @Sendable (LanguageModelSession) async throws -> Result
    ) async throws -> Result {
        if let provider {
            return try await provider.respond(instructions: instructions, body)
        }
        return try await body(LanguageModelSession(instructions: instructions))
    }

    func respond(with adapter: LanguageModelAdapter, instructions: String, prompt: String) async throws -> String? {
        try await provider?.respond(with: adapter, instructions: instructions, prompt: prompt)
    }

    func respondSections(headings: [String], instructions: String, prompt: String) async throws -> [[String]] {
        let points = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), maximumElements: 6)
        // Property names stay simple identifiers; the heading itself is the description.
        let properties = headings.enumerated().map { index, heading in
            DynamicGenerationSchema.Property(name: "section\(index + 1)", description: heading, schema: points)
        }
        let root = DynamicGenerationSchema(name: "TemplateSections", description: "Points under the user's headings", properties: properties)
        let schema = try GenerationSchema(root: root, dependencies: [])
        let count = headings.count
        return try await withSession(instructions: instructions) { session in
            let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: 1_000)
            let content = try await session.respond(to: prompt, schema: schema, options: options).content
            return try (0..<count).map { index in
                try content.value([String].self, forProperty: "section\(index + 1)")
            }
        }
    }
}

extension Error {
    /// Cancellation, or a downloaded model that has to wait for the app's foreground: the
    /// work stops and continues later. Every other failure is handled where it happens.
    var endsWork: Bool {
        self is CancellationError || (self as? LocalModelError) == .requiresForeground
    }
}

/// Rethrows errors that end the work (`Error.endsWork`); a cancelled task counts too.
func rethrowIfEndingWork(_ error: any Error) throws {
    try Task.checkCancellation()
    if error.endsWork { throw error }
}

enum SummarizationError: LocalizedError {
    case emptyInput
    case sectionsUnsupported

    var errorDescription: String? {
        switch self {
        case .emptyInput: "Es gibt keinen Text, der zusammengefasst werden kann."
        case .sectionsUnsupported: "Eigene Abschnitte werden von diesem Sprachmodell nicht unterstützt."
        }
    }
}
