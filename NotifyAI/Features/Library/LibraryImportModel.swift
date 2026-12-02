//
//  LibraryImportModel.swift
//  NotifyAI
//

import Foundation
import NotifyAIServices
import Observation

/// What the library needs from the import service. `ImportService` is the one implementation;
/// tests pass a stand-in.
@MainActor
protocol NoteImporting {
    func importFile(at url: URL) async throws -> UUID
    func importImage(data: Data) async throws -> UUID
}

extension ImportService: NoteImporting {}

/// View state of an import started from the library: whether one is running and what went
/// wrong. The view only presents it and hands over what the user picked.
///
/// The model does not select the new note: it returns the identifier and the view passes it
/// to the navigation. Imports are one at a time; a second request while one runs is ignored.
@MainActor
@Observable
final class LibraryImportModel {
    private(set) var isImporting = false
    /// The message of the last failure, shown until the user dismisses it.
    var errorMessage: String?

    /// Imports the file the user picked.
    /// - Returns: The identifier of the new note, `nil` if the import failed or another runs.
    func importFile(at url: URL, using importer: some NoteImporting) async -> UUID? {
        await run { try await importer.importFile(at: url) }
    }

    /// Imports a photo. `load` reads its data, e.g. from the photo picker; it runs inside the
    /// import, so a photo that cannot be read is reported like any other failure.
    func importPhoto(loading load: () async throws -> Data?, using importer: some NoteImporting) async -> UUID? {
        await run {
            guard let data = try await load() else { throw ImportError.unreadableFile }
            return try await importer.importImage(data: data)
        }
    }

    /// A failure that happens before an import starts, e.g. the file picker.
    func report(_ error: any Error) {
        errorMessage = error.localizedDescription
    }

    private func run(_ operation: () async throws -> UUID) async -> UUID? {
        guard !isImporting else { return nil }
        isImporting = true
        defer { isImporting = false }
        do {
            return try await operation()
        } catch {
            report(error)
            return nil
        }
    }
}
