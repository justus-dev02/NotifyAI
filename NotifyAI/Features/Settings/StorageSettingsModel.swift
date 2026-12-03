//
//  StorageSettingsModel.swift
//  NotifyAI
//

import Foundation
import NotifyAILanguageModels
import NotifyAINeuralModels
import NotifyAITranscription
import Observation

/// A store of downloaded models that can be emptied. The Whisper, neural and language model managers
/// are the implementations; tests pass stand-ins.
@MainActor
protocol ModelRemoving {
    func deleteAll() async throws
}

extension WhisperModelManager: ModelRemoving {}
extension NeuralModelManager: ModelRemoving {}
extension LanguageModelManager: ModelRemoving {}

/// View state of deleting the downloaded models from the storage settings: whether it runs and
/// what went wrong. The view asks for confirmation and presents the state; the order of the
/// steps lives here.
@MainActor
@Observable
final class StorageSettingsModel {
    private(set) var isDeletingModels = false
    /// The message of the last failure, shown until the user dismisses it.
    var modelMessage: String?

    /// Deletes the models of every store in order and gives up the reserved speech packs. The
    /// first failure ends the run and is reported; what was deleted before stays deleted.
    /// A second request while one runs is ignored.
    /// - Returns: Whether everything was deleted.
    @discardableResult
    func deleteModels(
        in stores: [any ModelRemoving],
        releasingSpeechPacks release: () async -> Void
    ) async -> Bool {
        guard !isDeletingModels else { return false }
        isDeletingModels = true
        defer { isDeletingModels = false }
        do {
            for store in stores {
                try await store.deleteAll()
            }
            await release()
            return true
        } catch {
            modelMessage = error.localizedDescription
            return false
        }
    }
}
