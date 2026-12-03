//
//  LanguageModelManager.swift
//  NotifyAILanguageModels
//

import Foundation
import NotifyAICore
import NotifyAIPersistence
import NotifyAISupport
import Observation
import OSLog

/// Downloads and deletes the language models of the catalog, for the settings. Uses the
/// network only when the user starts a download; the models then run offline.
@MainActor
@Observable
public final class LanguageModelManager {
    private(set) var states: [LocalLanguageModel.ID: ModelInstallState] = [:]
    /// Everything below the models folder, including partial downloads.
    public private(set) var downloadedBytes: Int64 = 0

    @ObservationIgnored public let provider: LanguageModelProvider
    @ObservationIgnored private var downloads: [LocalLanguageModel.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "NotifyAI", category: "LanguageModels")

    package init(provider: LanguageModelProvider) {
        self.provider = provider
    }

    private var store: LanguageModelStore { provider.store }

    public func state(for model: LocalLanguageModel) -> ModelInstallState {
        states[model.id] ?? .notInstalled
    }

    public func isInstalled(_ model: LocalLanguageModel) -> Bool {
        state(for: model).isInstalled
    }

    /// Re-reads the installation state from disk, off the main actor.
    public func refresh() async {
        let store = store
        let (installed, total) = await BackgroundWork.run(priority: .utility) {
            let installed = LocalLanguageModel.catalog.reduce(into: [LocalLanguageModel.ID: Int64]()) { result, model in
                if store.isInstalled(model) {
                    result[model.id] = store.sizeOnDisk(of: model)
                }
            }
            return (installed, StorageLocations.allocatedSize(of: store.directory))
        }
        for model in LocalLanguageModel.catalog where downloads[model.id] == nil {
            states[model.id] = installed[model.id].map { .installed(bytes: $0) } ?? .notInstalled
        }
        downloadedBytes = total
    }

    /// Downloads a model. Refused before the first byte if the volume lacks the space.
    public func download(_ model: LocalLanguageModel) {
        guard downloads[model.id] == nil, model.fitsThisDevice else { return }
        let store = store
        let folder = store.folder(for: model)
        if let available = StorageLocations.availableCapacity(at: store.directory),
           available < model.downloadSize - store.sizeOnDisk(of: model) + Self.spaceReserve {
            states[model.id] = .failed(message: String(
                localized: "Nicht genug freier Speicher: \(model.name) braucht \(model.downloadSize.formatted(.byteCount(style: .file))).",
                bundle: .module
            ))
            return
        }
        states[model.id] = .downloading(progress: 0)
        downloads[model.id] = Task { [weak self] in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let snapshot = try await HubDownload.fetch(model, into: folder) { progress in
                    self?.updateProgress(progress.fractionCompleted, for: model)
                }
                try Task.checkCancellation()
                try store.markReady(model, snapshot: snapshot)
                self?.finishDownload(of: model, result: .installed(bytes: store.sizeOnDisk(of: model)))
                self?.logger.info("Downloaded \(model.repository, privacy: .public)")
                await self?.refresh()
            } catch {
                let wasCancelled = error is CancellationError || Task.isCancelled
                if !wasCancelled {
                    self?.logger.error("Downloading \(model.repository, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                }
                // A partial download is useless: a new download starts over.
                try? store.delete(model)
                self?.finishDownload(of: model, result: wasCancelled ? .notInstalled : .failed(
                    message: String(localized: "Download fehlgeschlagen. Bitte prüfe die Internetverbindung und versuche es erneut.", bundle: .module)
                ))
                await self?.refresh()
            }
        }
    }

    public func cancelDownload(of model: LocalLanguageModel) {
        downloads[model.id]?.cancel()
    }

    /// Deletes one model. If it is the chosen one, summaries go back to Apple Intelligence;
    /// the caller changes the setting (`AnalysisSettings.languageModel`).
    public func delete(_ model: LocalLanguageModel) async throws {
        cancelDownload(of: model)
        // Loaded weights are released first; a running request keeps its own copy.
        await LanguageModelProvider.releaseMemory()
        do {
            try store.delete(model)
        } catch {
            logger.error("Deleting \(model.repository, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        states[model.id] = .notInstalled
        await refresh()
    }

    /// Deletes every downloaded language model.
    public func deleteAll() async throws {
        for model in LocalLanguageModel.catalog {
            cancelDownload(of: model)
        }
        await LanguageModelProvider.releaseMemory()
        try store.deleteAll()
        logger.info("Deleted all language models")
        await refresh()
    }

    // MARK: - Private

    /// Space left free besides the download, so the system and recordings keep room.
    private static let spaceReserve: Int64 = 500_000_000

    private func updateProgress(_ fraction: Double, for model: LocalLanguageModel) {
        guard downloads[model.id] != nil, case .downloading(let current) = states[model.id] else { return }
        // Progress arrives very often; one-percent steps are plenty for the UI.
        if fraction - current >= 0.01 || (fraction >= 1 && current < 1) {
            states[model.id] = .downloading(progress: min(fraction, 1))
        }
    }

    private func finishDownload(of model: LocalLanguageModel, result: ModelInstallState) {
        downloads[model.id] = nil
        states[model.id] = result
    }
}
