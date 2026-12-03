//
//  HuggingFaceBridge.swift
//  NotifyAILanguageModels
//

import Foundation
// Private: swift-huggingface imports RegexBuilder (and swift-transformers' Tokenizers imports
// swift-huggingface), whose String extensions would otherwise reach every module that sees
// this one, tests included: even `#Predicate` would read strings as regular expressions.
private import HuggingFace
internal import MLXLMCommon
private import Tokenizers

/// Downloads a model's files from Hugging Face into the app's own model folder.
///
/// The files go to `Application Support/NotifyAI/Models/LanguageModels/<repo>`, not to the
/// shared Hugging Face cache: the system may purge caches, and the app's storage overview
/// counts and deletes its own folders. swift-huggingface downloads into a cache and copies to
/// a destination; with the cache inside the model's folder and no destination, every file is
/// stored once, and the model loads from the cache's snapshot of the pinned commit. The
/// request is anonymous (every model in the catalog is public), so no token from the
/// environment is sent.
enum HubDownload {
    /// - Returns: The snapshot folder with the model's files.
    static func fetch(
        _ model: LocalLanguageModel,
        into folder: URL,
        progress: @escaping @MainActor @Sendable (Progress) -> Void
    ) async throws -> URL {
        guard let repo = Repo.ID(rawValue: model.repository) else {
            throw LocalModelError.invalidRepository(model.repository)
        }
        let client = HubClient(
            host: HubClient.defaultHost,
            userAgent: "NotifyAI",
            bearerToken: nil,
            cache: HubCache(cacheDirectory: folder)
        )
        return try await client.downloadSnapshot(
            of: repo,
            revision: model.revision,
            matching: LocalLanguageModel.downloadPatterns,
            maxConcurrentDownloads: 4,
            progressHandler: progress
        )
    }
}

/// Hands MLX the folder of a model that is already downloaded. Loading a model for a request
/// never touches the network; a missing model is an error the settings explain.
struct InstalledModelDownloader: MLXLMCommon.Downloader {
    let folder: URL
    let isInstalled: Bool

    func download(
        id: String,
        revision: String?,
        matching patterns: [String],
        useLatest: Bool,
        progressHandler: @Sendable @escaping (Progress) -> Void
    ) async throws -> URL {
        guard isInstalled else { throw LocalModelError.notInstalled(id) }
        return folder
    }
}

/// Loads the tokenizer of a downloaded model with swift-transformers.
struct TransformersTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(try await AutoTokenizer.from(modelFolder: directory))
    }
}

/// A swift-transformers tokenizer as the tokenizer MLX expects.
private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? {
        upstream.convertTokenToId(token)
    }

    func convertIdToToken(_ id: Int) -> String? {
        upstream.convertIdToToken(id)
    }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

/// Why a downloaded model could not be used.
package enum LocalModelError: LocalizedError, Equatable {
    case invalidRepository(String)
    case notInstalled(String)
    /// iOS lets apps use the GPU only in the foreground. The work waits until the app is
    /// active again (`ProcessingCoordinator` queues it), it is not done without the model.
    case requiresForeground
    case unsupportedSystem

    package var errorDescription: String? {
        switch self {
        case .invalidRepository(let id):
            String(localized: "Ungültiges Modell: \(id)", bundle: .module)
        case .notInstalled(let id):
            String(localized: "Das Sprachmodell \(id) ist nicht geladen.", bundle: .module)
        case .requiresForeground:
            String(localized: "Das geladene Sprachmodell arbeitet nur, während NotifyAI geöffnet ist.", bundle: .module)
        case .unsupportedSystem:
            LocalLanguageModel.unsupportedSystemReason
        }
    }
}
