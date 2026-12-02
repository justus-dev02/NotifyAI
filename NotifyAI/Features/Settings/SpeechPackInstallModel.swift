//
//  SpeechPackInstallModel.swift
//  NotifyAI
//

import NotifyAICore
import NotifyAIServices
import Observation
import Speech

/// What the settings need from Apple Speech's language packs: whether one is installed and
/// downloading it. `AppleSpeechAssets` is the implementation; tests pass a stand-in.
@MainActor
protocol SpeechPackProviding {
    func status(for language: TranscriptionLanguage) async -> AssetInventory.Status
    func install(for language: TranscriptionLanguage) async throws
}

/// Apple Speech's language packs, read and installed through `AppleSpeechEngine`.
struct AppleSpeechAssets: SpeechPackProviding {
    func status(for language: TranscriptionLanguage) async -> AssetInventory.Status {
        await AppleSpeechEngine.assetStatus(for: language)
    }

    func install(for language: TranscriptionLanguage) async throws {
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) {
            try await AppleSpeechEngine.installAssetsIfNeeded(for: locale)
        }
    }
}

/// View state of a language pack in the settings: its status and the one-time download.
@MainActor
@Observable
final class SpeechPackInstallModel {
    /// `nil` until it is read for the first time.
    private(set) var status: AssetInventory.Status?
    private(set) var isInstalling = false
    /// Why the last download did not finish.
    private(set) var installError: String?

    func refresh(for language: TranscriptionLanguage, using provider: some SpeechPackProviding) async {
        status = await provider.status(for: language)
    }

    /// Downloads the pack and reads the status again. A second request while one runs is ignored.
    func install(for language: TranscriptionLanguage, using provider: some SpeechPackProviding) async {
        guard !isInstalling else { return }
        isInstalling = true
        installError = nil
        defer { isInstalling = false }
        do {
            try await provider.install(for: language)
        } catch {
            installError = error.localizedDescription
        }
        await refresh(for: language, using: provider)
    }
}
