//
//  LanguageModelProvider.swift
//  NotifyAILanguageModels
//

import Foundation
import FoundationModels
internal import MLX
internal import MLXFoundationModels
internal import MLXLLM
internal import MLXLMCommon
import NotifyAICore
import NotifyAISupport
import OSLog
import Synchronization

/// The language model a request is answered with.
public enum LanguageModelEngine: Hashable, Sendable {
    case appleIntelligence
    case local(LocalLanguageModel)

    /// "Apple Intelligence" or the model's name, for messages about the summary.
    public var displayName: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .local(let model): model.name
        }
    }

    /// How a summary written with this engine is labelled.
    package var summarySource: NoteSummary.Source {
        switch self {
        case .appleIntelligence: .appleIntelligence
        case .local: .localModel
        }
    }

    package var modelName: String? {
        switch self {
        case .appleIntelligence: nil
        case .local(let model): model.name
        }
    }

    /// Tokens of text one request may carry. Apple's model is asked for its context size every
    /// time: it depends on the device and the system version (4096 or 8192 tokens), and
    /// reading it costs microseconds.
    package var inputTokenBudget: Int {
        switch self {
        case .appleIntelligence: Self.inputTokenBudget(contextSize: SystemLanguageModel.default.contextSize)
        case .local(let model): model.inputTokenBudget
        }
    }

    /// Tokens of raw text one request condenses, except for a chapter. It does not grow with
    /// Apple's context: an excerpt yields a fixed number of notes at most, and a summary
    /// written from a long raw text names fewer parts and numbers than one written from
    /// notes about it (measured, docs/Quality.md).
    package var excerptTokenBudget: Int {
        switch self {
        case .appleIntelligence: min(inputTokenBudget, Self.minimumInputTokenBudget)
        case .local(let model): model.inputTokenBudget
        }
    }

    /// Tokens a summary may have. A summary cut off at the limit is invalid and lost, so a
    /// larger context, whose requests carry more content, also leaves more room to answer.
    package var maximumResponseTokens: Int {
        switch self {
        case .appleIntelligence: Self.maximumResponseTokens(contextSize: SystemLanguageModel.default.contextSize)
        case .local: 1_000
        }
    }

    package static func maximumResponseTokens(contextSize: Int) -> Int {
        contextSize >= 8_192 ? 1_500 : 1_000
    }

    /// The budget of the smallest context Apple's model has had (4096 tokens).
    package static let minimumInputTokenBudget = 1_800
    /// Tokens for instructions, the output schema and the response.
    private static let reservedTokens = 2_048

    /// The text budget of a context of `contextSize` tokens: what the fixed parts leave, minus
    /// an eighth, because sizes of sentences are added up and estimated where the tokenizer
    /// is not available. 4096 tokens give 1800, 8192 give 5376.
    package static func inputTokenBudget(contextSize: Int) -> Int {
        max(minimumInputTokenBudget, (contextSize - reservedTokens) * 7 / 8)
    }
}

/// Answers the requests of summaries and "Notizen fragen" with the model the user chose:
/// Apple Intelligence or a downloaded model, which runs with MLX through the same
/// Foundation Models session API (`LanguageModelSession(model:)`), so prompts, guided
/// generation (`@Generable`) and options stay the same for both.
///
/// iOS forbids GPU work in the background. While the app is not in the foreground, a request
/// to a downloaded model throws `LocalModelError.requiresForeground`, and requests that
/// are running when the app leaves the foreground are cancelled with the same error; the
/// processing queue keeps the job and continues it when the app is active again. The
/// model's memory is released at the same time.
public final class LanguageModelProvider: Sendable {
    private struct State {
        var choice: LanguageModelChoice
        var isInForeground = true
        /// Requests to a downloaded model that are running, to cancel them when the app
        /// leaves the foreground.
        var running: [UUID: Task<Void, Never>] = [:]
        var interrupted: Set<UUID> = []
    }

    package let store: LanguageModelStore
    private let state: Mutex<State>
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "NotifyAI", category: "LanguageModels")

    package init(store: LanguageModelStore, choice: LanguageModelChoice) {
        self.store = store
        state = Mutex(State(choice: choice))
    }

    // MARK: - Choice

    public var choice: LanguageModelChoice {
        state.withLock { $0.choice }
    }

    /// Called when the setting changes. Releases a model that is no longer chosen.
    public func select(_ choice: LanguageModelChoice) {
        let previous = state.withLock { state in
            defer { state.choice = choice }
            return state.choice
        }
        guard previous != choice, case .local = previous else { return }
        Task { await Self.releaseMemory() }
    }

    /// The engine requests use now. A chosen model that is no longer in the catalog falls
    /// back to Apple Intelligence.
    public var engine: LanguageModelEngine {
        switch choice {
        case .appleIntelligence:
            return .appleIntelligence
        case .local(let id):
            guard let model = LocalLanguageModel.model(id: id) else { return .appleIntelligence }
            return .local(model)
        }
    }

    /// Whether the chosen model can answer a request in `language` right now. Downloaded
    /// models write every language of the app, so only Apple's model checks the language.
    public func availability(for language: TranscriptionLanguage) -> LanguageModelAvailability {
        switch engine {
        case .appleIntelligence:
            .current(for: language)
        case .local(let model):
            .local(model, isInstalled: store.isInstalled(model))
        }
    }

    // MARK: - Requests

    /// Runs `body` with a fresh session of the chosen model. A fresh session per request: the
    /// transcript must not accumulate in the context.
    package func respond<Result: Sendable>(
        instructions: String,
        _ body: @escaping @Sendable (LanguageModelSession) async throws -> Result
    ) async throws -> Result {
        switch engine {
        case .appleIntelligence:
            return try await body(LanguageModelSession(instructions: instructions))
        case .local(let model):
            return try await respondLocally(with: model, instructions: instructions, adapter: nil, body)
        }
    }

    /// Answers one plain-text request with `adapter` on the chosen model, or returns `nil`
    /// when the adapter does not belong to it (another model, Apple Intelligence) or is
    /// missing from this build. Greedy decoding: the adapter learned one answer per input.
    package func respond(
        with adapter: LanguageModelAdapter,
        instructions: String,
        prompt: String,
        maximumResponseTokens: Int = 200
    ) async throws -> String? {
        guard adapter.fits(engine), case .local(let model) = engine, let adapterDirectory = adapter.directory else {
            return nil
        }
        return try await respondLocally(with: model, instructions: instructions, adapter: (adapter, adapterDirectory)) { session in
            let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: maximumResponseTokens)
            return try await session.respond(to: prompt, options: options).content
        }
    }

    /// Exact token counts where the model offers them; `nil` means estimate.
    package var tokenCounter: (@Sendable (String) async -> Int?)? {
        guard case .appleIntelligence = engine else { return nil }
        if #available(iOS 26.4, macOS 26.4, *) {
            return { text in try? await SystemLanguageModel.default.tokenCount(for: text) }
        }
        return nil
    }

    // MARK: - Foreground

    /// Called by the app when it enters or leaves the foreground (iOS). Leaving cancels
    /// running requests to a downloaded model and releases its memory.
    public func setInForeground(_ isInForeground: Bool) {
        let cancelled = state.withLock { state -> [Task<Void, Never>] in
            state.isInForeground = isInForeground
            guard !isInForeground else { return [] }
            state.interrupted.formUnion(state.running.keys)
            return Array(state.running.values)
        }
        guard !isInForeground else { return }
        if !cancelled.isEmpty {
            logger.info("Leaving the foreground; interrupting \(cancelled.count, privacy: .public) language model requests")
        }
        cancelled.forEach { $0.cancel() }
        Task { await Self.releaseMemory() }
    }

    /// Frees the GPU memory of every loaded model. The next request loads it again.
    package static func releaseMemory() async {
        guard LocalLanguageModel.isSupportedOnThisSystem else { return }
        if #available(iOS 27.0, macOS 27.0, *) {
            await MLXLanguageModel.evictAll()
        }
        // Evicting drops the weights; the buffers MLX keeps for reuse are freed here.
        Memory.clearCache()
    }

    /// Releases the chosen downloaded model's memory, if one is chosen. Apple Intelligence
    /// runs outside the app and holds nothing here.
    public func releaseLocalModelMemory() async {
        guard case .local = engine else { return }
        await Self.releaseMemory()
    }

    /// Bytes of freed GPU buffers MLX keeps for reuse. Without a limit the pool grows to the
    /// largest context a request used and stays there; on the iPhone that memory belongs to
    /// the rest of the app. The weights are not part of the pool.
    static var bufferCacheLimit: Int {
        #if os(iOS)
        256 * 1_024 * 1_024
        #else
        2 * 1_024 * 1_024 * 1_024
        #endif
    }

    /// Applies `bufferCacheLimit` once, before the first model runs.
    private static let limitBufferCache: Void = {
        Memory.cacheLimit = bufferCacheLimit
    }()

    // MARK: - Private

    private func respondLocally<Result: Sendable>(
        with model: LocalLanguageModel,
        instructions: String,
        adapter: (LanguageModelAdapter, URL)?,
        _ body: @escaping @Sendable (LanguageModelSession) async throws -> Result
    ) async throws -> Result {
        guard LocalLanguageModel.isSupportedOnThisSystem else { throw LocalModelError.unsupportedSystem }
        guard let folder = store.modelDirectory(for: model) else { throw LocalModelError.notInstalled(model.name) }
        Self.limitBufferCache

        let id = UUID()
        let result = Mutex<Swift.Result<Result, any Error>?>(nil)
        let task = Task<Void, Never> {
            do {
                let session = try Self.localSession(for: model, folder: folder, adapter: adapter, instructions: instructions)
                let value = try await body(session)
                result.withLock { $0 = .success(value) }
            } catch {
                result.withLock { $0 = .failure(error) }
            }
        }
        let isAllowed = state.withLock { state in
            guard state.isInForeground else { return false }
            state.running[id] = task
            return true
        }
        guard isAllowed else {
            task.cancel()
            throw LocalModelError.requiresForeground
        }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        let wasInterrupted = state.withLock { state in
            state.running[id] = nil
            return state.interrupted.remove(id) != nil
        }
        // Cancelled because the app left the foreground, not by the caller: the work waits.
        if wasInterrupted, !Task.isCancelled {
            throw LocalModelError.requiresForeground
        }
        try Task.checkCancellation()
        switch result.withLock({ $0 }) {
        case .success(let value): return value
        case .failure(let error): throw error
        case nil: throw CancellationError()
        }
    }

    /// A session with a downloaded model. MLX keeps loaded models in a shared cache, so a new
    /// `MLXLanguageModel` per request does not load the weights again.
    ///
    /// With an adapter, the session uses a second cache entry: the model with the adapter,
    /// sharing the base model's weights (`AdaptedModelLoader`), so both can run at once.
    private static func localSession(
        for model: LocalLanguageModel,
        folder: URL,
        adapter: (LanguageModelAdapter, URL)?,
        instructions: String
    ) throws -> LanguageModelSession {
        guard #available(iOS 27.0, macOS 27.0, *) else { throw LocalModelError.unsupportedSystem }
        let base = baseLanguageModel(for: model, folder: folder)
        guard let (adapter, adapterDirectory) = adapter else {
            return LanguageModelSession(model: base, tools: [], instructions: instructions)
        }
        let adapted = MLXLanguageModel(
            // The id is the cache's key: the adapted model must not replace the base model.
            configuration: ModelConfiguration(id: "\(model.repository)+\(adapter.name)", revision: model.revision),
            capabilities: [],
            weightsLocation: { _ in folder },
            load: { _, _ in
                try await AdaptedModelLoader.container(
                    sharing: base.loadContainer(),
                    folder: folder,
                    adapter: adapterDirectory
                )
            }
        )
        return LanguageModelSession(model: adapted, tools: [], instructions: instructions)
    }

    @available(iOS 27.0, macOS 27.0, *)
    private static func baseLanguageModel(for model: LocalLanguageModel, folder: URL) -> MLXLanguageModel {
        MLXLanguageModel(
            configuration: model.configuration,
            // Grammar-constrained decoding for `@Generable`. Reasoning is not declared, so
            // models that can think (Qwen3) answer directly.
            capabilities: [.guidedGeneration],
            weightsLocation: { _ in folder },
            load: { configuration, progress in
                try await loadModelContainer(
                    from: InstalledModelDownloader(folder: folder, isInstalled: true),
                    using: TransformersTokenizerLoader(),
                    configuration: configuration,
                    progress: progress
                )
            }
        )
    }
}
