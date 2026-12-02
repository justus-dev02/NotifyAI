//
//  EmbeddingModelInstallModel.swift
//  NotifyAI
//

import NotifyAIServices
import Observation

/// What the search settings need from the knowledge index: whether the meaning model is
/// installed for a language, and downloading it. `KnowledgeIndexService` is the implementation.
@MainActor
protocol EmbeddingModelInstalling {
    func embeddingModelStatus(for languageCode: String) -> EmbeddingModelStatus
    func installEmbeddingModel(for languageCode: String) async throws -> Bool
}

extension KnowledgeIndexService: EmbeddingModelInstalling {}

/// View state of the search model in the settings: its status for the language and the
/// one-time download. The view shows the state and starts the download.
@MainActor
@Observable
final class EmbeddingModelInstallModel {
    /// `nil` until it is read for the first time.
    private(set) var status: EmbeddingModelStatus?
    private(set) var isInstalling = false
    /// Why the last download did not finish.
    private(set) var installError: String?

    func refresh(for languageCode: String, using installer: some EmbeddingModelInstalling) {
        status = installer.embeddingModelStatus(for: languageCode)
    }

    /// Downloads the model and reads the status again. A second request while one runs is
    /// ignored.
    func install(for languageCode: String, using installer: some EmbeddingModelInstalling) async {
        guard !isInstalling else { return }
        isInstalling = true
        installError = nil
        defer { isInstalling = false }
        do {
            if try await !installer.installEmbeddingModel(for: languageCode) {
                installError = String(localized: "Das Modell ist gerade nicht verfügbar. Versuche es später erneut.")
            }
        } catch {
            installError = String(localized: "Das Modell konnte nicht geladen werden: \(error.localizedDescription)")
        }
        refresh(for: languageCode, using: installer)
    }
}
