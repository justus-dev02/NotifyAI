//
//  LibraryImportModelTests.swift
//  NotifyAITests
//
//  The state of an import started from the library: running, finished, failed.
//

import Foundation
@testable import NotifyAI
import Testing

@Suite("Library import model", .timeLimit(.minutes(1)))
@MainActor
struct LibraryImportModelTests {
    private struct Failure: LocalizedError {
        var errorDescription: String? { "Unreadable." }
    }

    /// Imports that answer with an identifier or fail, and wait for a gate when asked to.
    private final class Importer: NoteImporting {
        var result: Result<UUID, Failure> = .success(UUID())
        var gate: (@Sendable () async -> Void)?
        private(set) var imageSizes: [Int] = []

        func importFile(at url: URL) async throws -> UUID {
            await gate?()
            return try result.get()
        }

        func importImage(data: Data) async throws -> UUID {
            imageSizes.append(data.count)
            return try result.get()
        }
    }

    @Test("A finished import returns the note and is no longer running")
    func importsAFile() async {
        let importer = Importer()
        let model = LibraryImportModel()
        let id = await model.importFile(at: URL(filePath: "/tmp/a.pdf"), using: importer)
        #expect(id == importer.result.success)
        #expect(!model.isImporting)
        #expect(model.errorMessage == nil)
    }

    @Test("A failed import reports the message and returns no note")
    func reportsAFailure() async {
        let importer = Importer()
        importer.result = .failure(Failure())
        let model = LibraryImportModel()
        let id = await model.importFile(at: URL(filePath: "/tmp/a.pdf"), using: importer)
        #expect(id == nil)
        #expect(model.errorMessage == "Unreadable.")
        #expect(!model.isImporting)
    }

    @Test("A photo without data is a failure, and the importer is not called")
    func photoWithoutData() async {
        let importer = Importer()
        let model = LibraryImportModel()
        let id = await model.importPhoto(loading: { nil }, using: importer)
        #expect(id == nil)
        #expect(model.errorMessage != nil)
        #expect(importer.imageSizes.isEmpty)
    }

    @Test("A photo is handed to the importer with its data")
    func importsAPhoto() async {
        let importer = Importer()
        let model = LibraryImportModel()
        let id = await model.importPhoto(loading: { Data(repeating: 1, count: 5) }, using: importer)
        #expect(id != nil)
        #expect(importer.imageSizes == [5])
    }

    @Test("While an import runs, another request is ignored")
    func oneImportAtATime() async {
        let importer = Importer()
        let release = AsyncStream<Void>.makeStream()
        importer.gate = { for await _ in release.stream { return } }
        let model = LibraryImportModel()

        let first = Task { await model.importFile(at: URL(filePath: "/tmp/a.pdf"), using: importer) }
        await waitUntil { model.isImporting }
        let second = await model.importFile(at: URL(filePath: "/tmp/b.pdf"), using: importer)
        #expect(second == nil)
        #expect(model.errorMessage == nil)

        release.continuation.yield()
        #expect(await first.value != nil)
        #expect(!model.isImporting)
    }

    @Test("A failure before an import, such as the file picker, is shown the same way")
    func reportsAPickerFailure() {
        let model = LibraryImportModel()
        model.report(Failure())
        #expect(model.errorMessage == "Unreadable.")
    }
}

private extension Result where Success == UUID {
    var success: UUID? { try? get() }
}
