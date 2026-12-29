//
//  IntegrationService.swift
//  NotifyAIIntegrations
//

import Foundation
import NotifyAICore
import NotifyAIExport
import NotifyAIPersistence
import NotifyAIProcessing
import NotifyAISettings
import NotifyAISupport
import Observation
import OSLog

/// A place outside the app that notes can be sent to.
public enum IntegrationTarget: String, CaseIterable, Identifiable, Sendable {
    case obsidian

    public var id: String { rawValue }

    /// Product names; they are not translated.
    public var name: String {
        switch self {
        case .obsidian: "Obsidian"
        }
    }

    public var symbolName: String {
        switch self {
        case .obsidian: "folder"
        }
    }
}

/// What happened when a note was sent somewhere.
public enum IntegrationEvent: Sendable {
    case exported(IntegrationTarget, noteID: UUID, location: URL?)
    case failed(IntegrationTarget, noteID: UUID, message: String)
}

/// Sends notes to an Obsidian folder: on request, and automatically when a note is
/// ready if the user turned that on.
///
/// Nothing is written unless the user picked a folder, and nothing is sent over the network.
@MainActor
@Observable
public final class IntegrationService {
    /// Results of automatic exports, for notices.
    @ObservationIgnored public let events = EventChannel<IntegrationEvent>()
    /// Targets that are sending right now, by note.
    public private(set) var sending: [UUID: Set<IntegrationTarget>] = [:]

    @ObservationIgnored private let store: NoteStore
    @ObservationIgnored private let settings: IntegrationSettings
    @ObservationIgnored private var subscriptions: [EventSubscription] = []
    @ObservationIgnored private var automaticExports: Task<Void, Never>?

    package init(store: NoteStore, settings: IntegrationSettings, processing: ProcessingCoordinator) {
        self.store = store
        self.settings = settings
        processing.events.subscribe { [weak self] event in
            guard case .noteReady(let noteID) = event else { return }
            self?.noteBecameReady(noteID)
        }.store(in: &subscriptions)
    }

    // MARK: - Setup

    public func isConfigured(_ target: IntegrationTarget) -> Bool {
        switch target {
        case .obsidian: settings.obsidianBookmark != nil
        }
    }

    public func isAutomatic(_ target: IntegrationTarget) -> Bool {
        switch target {
        case .obsidian: settings.obsidianAutomatic
        }
    }

    /// Remembers the folder the user picked for Obsidian.
    public func setObsidianFolder(_ folder: URL) throws {
        settings.obsidianBookmark = try FolderBookmark.make(for: folder)
        settings.obsidianFolderName = folder.lastPathComponent
    }

    public func removeObsidianFolder() {
        settings.obsidianBookmark = nil
        settings.obsidianFolderName = nil
        settings.obsidianAutomatic = false
    }

    // MARK: - Sending

    /// Sends the note to a target.
    /// - Returns: Where it went, e.g. the file.
    @discardableResult
    public func send(_ note: Note, to target: IntegrationTarget) async throws -> URL? {
        let noteID = note.id
        sending[noteID, default: []].insert(target)
        defer { sending[noteID]?.remove(target) }
        let snapshot = MarkdownExporter.NoteSnapshot(note: note, segments: note.decodedTranscript())
        switch target {
        case .obsidian: return try await sendToObsidian(snapshot)
        }
    }

    private func sendToObsidian(_ snapshot: MarkdownExporter.NoteSnapshot) async throws -> URL {
        guard let bookmark = settings.obsidianBookmark else { throw IntegrationError.notConfigured(IntegrationTarget.obsidian.name) }
        let resolved: (folder: URL, renewed: Data?)
        do {
            resolved = try FolderBookmark.resolve(bookmark)
        } catch {
            throw IntegrationError.folderUnavailable
        }
        if let renewed = resolved.renewed { settings.obsidianBookmark = renewed }
        // The file stays on the device, so it always has the transcript.
        let options = MarkdownExporter.Options(includesTranscript: true, redactsPersonalData: settings.redactsPersonalData)
        return try await Self.write(snapshot, options: options, to: resolved.folder)
    }

    @concurrent
    private static func write(_ snapshot: MarkdownExporter.NoteSnapshot, options: MarkdownExporter.Options, to folder: URL) async throws -> URL {
        try FolderBookmark.withAccess(to: folder) {
            guard FileManager.default.isWritableFile(atPath: folder.path(percentEncoded: false)) else { throw IntegrationError.folderUnavailable }
            return try ObsidianExporter().export(snapshot, options: options, to: folder)
        }
    }

    // MARK: - Automatic

    /// Sends a note that just became ready to every target set to automatic, one after another.
    private func noteBecameReady(_ noteID: UUID) {
        let targets = IntegrationTarget.allCases.filter { isAutomatic($0) && isConfigured($0) }
        guard !targets.isEmpty else { return }
        let previous = automaticExports
        automaticExports = Task { [weak self] in
            await previous?.value
            for target in targets {
                await self?.sendAutomatically(noteID, to: target)
            }
        }
    }

    private func sendAutomatically(_ noteID: UUID, to target: IntegrationTarget) async {
        guard let note = store.note(id: noteID), note.status == .ready else { return }
        do {
            let location = try await send(note, to: target)
            events.send(.exported(target, noteID: noteID, location: location))
        } catch {
            Logger.processing.error("Sending to \(target.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            events.send(.failed(target, noteID: noteID, message: error.localizedDescription))
        }
    }
}
