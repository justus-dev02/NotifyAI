//
//  CoreMLSentenceEmbedder.swift
//  NotifyAISupport
//

import CoreML
import Foundation
import OSLog
import Synchronization

/// Meaning vectors from a sentence-embedding model of our own in Core ML: multilingual-e5-small,
/// reduced to Latin script and fine-tuned on synthetic questions about transcripts
/// (ml/README.md).
///
/// The model folder holds `manifest.json`, the tokenizer's `vocabulary.bin` and the compiled
/// model `model.mlmodelc` (ml/convert_coreml.py, ml/install_model.sh). Questions and passages
/// are embedded with the prefixes the model was trained with ("query: ", "passage: "); the
/// vector is the normalized mean of the token vectors, computed inside the model. Texts longer
/// than the model reads are cut, which the 25-word windows of the index never are.
///
/// One model covers every language in Latin script in one space: an English question and a
/// German note are compared directly. Other scripts go to `fallback`. The model is loaded on
/// first use and released two minutes after the last.
///
/// The app ships one model (`bundled`), so the search understands other words than the note's
/// without a download.
package final class CoreMLSentenceEmbedder: SentenceEmbedding, EmbeddingModelAssets {
    package struct Manifest: Codable, Sendable {
        let model: String
        let dimensions: Int
        /// Sequence lengths the model accepts; a text is padded to the next one.
        let lengths: [Int]
        let queryPrefix: String
        let passagePrefix: String
        let unknownID: Int32
        let beginID: Int32
        let endID: Int32
        let paddingID: Int32
    }

    private struct State {
        var model: MLModel?
        var lastUse = ContinuousClock.now
        var isUnloadScheduled = false
    }

    package let manifest: Manifest
    /// The quantization the folder holds ("int8"), part of the space.
    package let variant: String
    private let modelURL: URL
    private let tokenizer: SentencePieceTokenizer
    private let fallback: any SentenceEmbedding
    private let computeUnits: MLComputeUnits
    private let state = Mutex(State())
    private let logger = Logger.processing

    /// iOS lets apps in the background use no GPU, and notes are indexed there too.
    package static var defaultComputeUnits: MLComputeUnits {
        #if os(iOS)
        .cpuAndNeuralEngine
        #else
        .all
        #endif
    }

    /// The folder of the model the app ships.
    package static var bundledDirectory: URL? {
        Bundle.module.url(forResource: "SearchModel", withExtension: nil)
    }

    static let idleTimeout = Duration.seconds(120)
    static let spacePrefix = "coreml-"

    /// Languages written in Latin script, which the model's vocabulary covers.
    static let latinScriptLanguages: Set<String> = [
        "de", "en", "fr", "es", "it", "nl", "pt", "da", "sv", "nb", "no", "fi", "is", "pl", "cs", "sk", "sl", "hr",
        "bs", "sr-Latn", "ro", "hu", "tr", "ca", "eu", "gl", "et", "lv", "lt", "id", "ms", "vi", "tl", "sq", "ga", "cy",
    ]

    /// Loads the model folder; throws if a file is missing or invalid.
    package init(
        directory: URL,
        fallback: any SentenceEmbedding = ContextualSentenceEmbedder(),
        computeUnits: MLComputeUnits = defaultComputeUnits
    ) throws {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: directory.appending(path: "manifest.json")))
        let special = SentencePieceTokenizer.SpecialTokens(
            unknownID: manifest.unknownID, beginID: manifest.beginID, endID: manifest.endID, paddingID: manifest.paddingID
        )
        tokenizer = try SentencePieceTokenizer(vocabulary: Data(contentsOf: directory.appending(path: "vocabulary.bin")), special: special)
        modelURL = directory.appending(path: "model.mlmodelc", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: modelURL.path(percentEncoded: false)) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: modelURL.path(percentEncoded: false)])
        }
        let variant = (try? String(contentsOf: directory.appending(path: "variant.txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.variant = variant?.isEmpty == false ? variant ?? "" : "float16"
        self.manifest = manifest
        self.fallback = fallback
        self.computeUnits = computeUnits
    }

    /// The model the app ships; `nil`, with a message in the log, if it cannot be read.
    package static func bundled(fallback: any SentenceEmbedding = ContextualSentenceEmbedder()) -> CoreMLSentenceEmbedder? {
        guard let directory = bundledDirectory else {
            Logger.processing.fault("The app contains no search model")
            return nil
        }
        do {
            return try CoreMLSentenceEmbedder(directory: directory, fallback: fallback)
        } catch {
            Logger.processing.fault("The search model is unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The model family of a space this embedder produced, `nil` for other spaces.
    package static func family(of space: String) -> String? {
        space.hasPrefix(spacePrefix) ? space : nil
    }

    // MARK: - SentenceEmbedding

    package func vector(for text: String, languageCode: String) -> EmbeddingVector? {
        supports(languageCode)
            ? embed(text, prefix: manifest.passagePrefix, languageCode: languageCode)
            : fallback.vector(for: text, languageCode: languageCode)
    }

    package func queryVector(for text: String, languageCode: String) -> EmbeddingVector? {
        supports(languageCode)
            ? embed(text, prefix: manifest.queryPrefix, languageCode: languageCode)
            : fallback.queryVector(for: text, languageCode: languageCode)
    }

    package func space(for languageCode: String) -> String? {
        supports(languageCode) ? "\(Self.spacePrefix)\(manifest.model)-\(variant)" : fallback.space(for: languageCode)
    }

    private func supports(_ languageCode: String) -> Bool {
        Self.latinScriptLanguages.contains(languageCode) || Self.latinScriptLanguages.contains(String(languageCode.prefix(2)))
    }

    // MARK: - EmbeddingModelAssets

    /// This model is always there; for other scripts the fallback's may be a download.
    package func modelStatus(for languageCode: String) -> EmbeddingModelStatus {
        if supports(languageCode) { return .installed }
        return (fallback as? any EmbeddingModelAssets)?.modelStatus(for: languageCode) ?? .unsupported
    }

    package func installModel(for languageCode: String) async throws -> Bool {
        if supports(languageCode) { return true }
        return try await (fallback as? any EmbeddingModelAssets)?.installModel(for: languageCode) ?? false
    }

    // MARK: - Model

    /// The vector of `prefix + text`; `nil` for other scripts and if the model fails.
    private func embed(_ text: String, prefix: String, languageCode: String) -> EmbeddingVector? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, supports(languageCode), let longest = manifest.lengths.max() else { return nil }
        let ids = tokenizer.encode(prefix + trimmed, maximumLength: longest)
        guard let length = manifest.lengths.sorted().first(where: { $0 >= ids.count }) else { return nil }
        let vector: EmbeddingVector? = state.withLock { state in
            do {
                if state.model == nil {
                    let configuration = MLModelConfiguration()
                    configuration.computeUnits = computeUnits
                    state.model = try MLModel(contentsOf: modelURL, configuration: configuration)
                }
                state.lastUse = .now
                guard let model = state.model else { return nil }
                let input = try Self.input(ids: ids, length: length, padding: tokenizer.special.paddingID)
                let output = try model.prediction(from: input)
                guard let embedding = output.featureValue(for: "embedding")?.multiArrayValue else { return nil }
                return EmbeddingVector.normalized(Self.floats(embedding)).map(EmbeddingVector.init)
            } catch {
                logger.error("Core ML embedding failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        scheduleUnload()
        return vector
    }

    private static func input(ids: [Int32], length: Int, padding: Int32) throws -> MLDictionaryFeatureProvider {
        let shape = [1, NSNumber(value: length)]
        let tokens = try MLMultiArray(shape: shape, dataType: .int32)
        let mask = try MLMultiArray(shape: shape, dataType: .int32)
        let tokenPointer = tokens.dataPointer.bindMemory(to: Int32.self, capacity: length)
        let maskPointer = mask.dataPointer.bindMemory(to: Int32.self, capacity: length)
        for position in 0..<length {
            let isToken = position < ids.count
            tokenPointer[position] = isToken ? ids[position] : padding
            maskPointer[position] = isToken ? 1 : 0
        }
        return try MLDictionaryFeatureProvider(dictionary: ["input_ids": tokens, "attention_mask": mask])
    }

    private static func floats(_ array: MLMultiArray) -> [Float] {
        (0..<array.count).map { array[$0].floatValue }
    }

    // MARK: - Memory

    private func scheduleUnload() {
        let shouldSchedule = state.withLock { state in
            guard !state.isUnloadScheduled, state.model != nil else { return false }
            state.isUnloadScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        Task(priority: .background) { [weak self] in
            while true {
                try? await Task.sleep(for: Self.idleTimeout)
                guard let self else { return }
                let done = self.state.withLock { state in
                    guard ContinuousClock.now - state.lastUse >= Self.idleTimeout else { return false }
                    state.model = nil
                    state.isUnloadScheduled = false
                    return true
                }
                if done { return }
            }
        }
    }
}
