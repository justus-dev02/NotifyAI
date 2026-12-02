//
//  ViewModelTests.swift
//  NotifyAITests
//
//  The state behind sheets, rows and buttons: running, failed, finished, one at a time.
//

import Foundation
@testable import NotifyAI
import NotifyAICore
import NotifyAIServices
import Speech
import Testing

private struct Failure: LocalizedError {
    var errorDescription: String? { "Failed." }
}

@Suite("Async action model", .timeLimit(.minutes(1)))
@MainActor
struct AsyncActionModelTests {
    @Test("A finished action reports nothing and is no longer running")
    func finishes() async {
        let model = AsyncActionModel()
        let finished = await model.run {}
        #expect(finished)
        #expect(!model.isRunning)
        #expect(model.errorMessage == nil)
    }

    @Test("A failure is kept as a message and a new run clears it")
    func failsAndRecovers() async {
        let model = AsyncActionModel()
        let finished = await model.run { throw Failure() }
        #expect(!finished)
        #expect(model.errorMessage == "Failed.")
        #expect(await model.run {})
        #expect(model.errorMessage == nil)
    }

    @Test("A second request while one runs is ignored")
    func ignoresConcurrentRuns() async {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let model = AsyncActionModel()
        let first = Task { await model.run { for await _ in stream { return } } }
        while !model.isRunning { await Task.yield() }
        let ran = await model.run { Issue.record("must not run") }
        #expect(!ran)
        continuation.yield()
        #expect(await first.value)
    }
}

@Suite("Search model installation", .timeLimit(.minutes(1)))
@MainActor
struct EmbeddingModelInstallModelTests {
    private final class Installer: EmbeddingModelInstalling {
        var status = EmbeddingModelStatus.downloadable
        var result: Result<Bool, Failure> = .success(true)
        private(set) var installs = 0

        func embeddingModelStatus(for languageCode: String) -> EmbeddingModelStatus { status }

        func installEmbeddingModel(for languageCode: String) async throws -> Bool {
            installs += 1
            if case .success(true) = result { status = .installed }
            return try result.get()
        }
    }

    @Test("The status is read and installing updates it")
    func installs() async {
        let installer = Installer()
        let model = EmbeddingModelInstallModel()
        #expect(model.status == nil)
        model.refresh(for: "de", using: installer)
        #expect(model.status == .downloadable)
        await model.install(for: "de", using: installer)
        #expect(model.status == .installed)
        #expect(model.installError == nil)
        #expect(!model.isInstalling)
    }

    @Test("A model that is not available is explained and stays downloadable")
    func unavailable() async {
        let installer = Installer()
        installer.result = .success(false)
        let model = EmbeddingModelInstallModel()
        await model.install(for: "de", using: installer)
        #expect(model.installError != nil)
        #expect(model.status == .downloadable)
    }

    @Test("A failed download reports the reason")
    func failure() async {
        let installer = Installer()
        installer.result = .failure(Failure())
        let model = EmbeddingModelInstallModel()
        await model.install(for: "de", using: installer)
        #expect(model.installError?.contains("Failed.") == true)
        #expect(!model.isInstalling)
    }
}

@Suite("Diagnosis export", .timeLimit(.minutes(1)))
@MainActor
struct DiagnosticsExportModelTests {
    private struct Reporter: DiagnosticsReporting {
        func makeDiagnosticsReport(appVersion: String) async -> String { "report \(appVersion)" }
    }

    @Test("The report becomes the document to save")
    func createsDocument() async {
        let model = DiagnosticsExportModel()
        await model.createReport(appVersion: "1.0 (1)", using: Reporter())
        #expect(model.document?.text == "report 1.0 (1)")
        #expect(!model.isCreating)
    }
}

@Suite("User notices: attempt", .timeLimit(.minutes(1)))
@MainActor
struct UserNoticesAttemptTests {
    @Test("A failing action becomes a notice with the title and the message")
    func postsFailure() async {
        let notices = UserNotices()
        let finished = await notices.attempt("Not changed") { throw Failure() }
        #expect(!finished)
        #expect(notices.current?.title == "Not changed")
        #expect(notices.current?.message == "Failed.")
    }

    @Test("A finished action posts nothing")
    func staysQuiet() async {
        let notices = UserNotices()
        #expect(await notices.attempt("Not changed") {})
        #expect(notices.current == nil)
    }
}

@Suite("Speech pack installation", .timeLimit(.minutes(1)))
@MainActor
struct SpeechPackInstallModelTests {
    private final class Provider: SpeechPackProviding {
        var status = AssetInventory.Status.supported
        var failure: Failure?

        func status(for language: TranscriptionLanguage) async -> AssetInventory.Status { status }

        func install(for language: TranscriptionLanguage) async throws {
            if let failure { throw failure }
            status = .installed
        }
    }

    @Test("Installing updates the status")
    func installs() async {
        let provider = Provider()
        let model = SpeechPackInstallModel()
        await model.refresh(for: .german, using: provider)
        #expect(model.status == .supported)
        await model.install(for: .german, using: provider)
        #expect(model.status == .installed)
        #expect(model.installError == nil)
        #expect(!model.isInstalling)
    }

    @Test("A failed download is reported and the status stays")
    func fails() async {
        let provider = Provider()
        provider.failure = Failure()
        let model = SpeechPackInstallModel()
        await model.install(for: .german, using: provider)
        #expect(model.installError == "Failed.")
        #expect(model.status == .supported)
    }
}
