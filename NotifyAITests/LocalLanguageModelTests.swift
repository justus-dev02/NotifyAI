//
//  LocalLanguageModelTests.swift
//  NotifyAITests
//
//  The downloaded language models: the catalog, the setting, the store, waiting for the
//  foreground on iOS, and (with a fixture folder) a real model writing a real summary.
//
//  The real-model tests download about 1 GB, so they only run when this folder exists:
//
//    mkdir -p ~/Library/Caches/NotifyAILanguageModelFixtures
//
//  (or the environment variable NOTIFYAI_LANGUAGE_MODEL_FIXTURES is set). The sandboxed test
//  host may read but not write there, so the first run downloads Qwen3 1.7B with the app's
//  own download code into the test host's caches; later runs reuse it.
//

import Foundation
@testable import NotifyAI
@testable import NotifyAICore
@testable import NotifyAIKnowledge
@testable import NotifyAILanguageModels
@testable import NotifyAIPersistence
@testable import NotifyAIProcessing
@testable import NotifyAISettings
@testable import NotifyAISummarization
// `@testable` reveals the language model module's private dependencies (swift-huggingface
// imports RegexBuilder), so String calls of this test module may resolve to RegexBuilder's
// extensions; importing it here links it.
import RegexBuilder
import Testing

@Suite("Downloaded language models")
struct LocalLanguageModelCatalogTests {
    @Test("Every model is pinned to a commit, has a unique id and a plausible size")
    func catalogIsPinned() {
        let catalog = LocalLanguageModel.catalog
        #expect(Set(catalog.map(\.id)).count == catalog.count)
        for model in catalog {
            #expect(model.revision.count == 40, "\(model.id) must be pinned to a full commit hash")
            #expect(model.revision.allSatisfy { $0.isHexDigit })
            #expect(model.repository.split(separator: "/").count == 2)
            #expect(model.downloadSize > 500_000_000 && model.downloadSize < 10_000_000_000)
            // The weights and the context must fit beside the app.
            #expect(model.requiredMemory > model.downloadSize * 2)
            #expect(!model.extraEOSTokens.isEmpty)
        }
        #expect(catalog.filter(\.isRecommended).count == 1)
        #expect(catalog.map(\.downloadSize) == catalog.map(\.downloadSize).sorted(), "smallest first")
    }

    @Test("The catalog offers Qwen, Gemma, Llama and Ternary Bonsai")
    func catalogVendors() {
        let vendors = Set(LocalLanguageModel.catalog.map(\.vendor))
        #expect(vendors == ["Alibaba Qwen", "Google", "Meta", "PrismML"])
    }

    @Test("The choice survives the round trip through the settings")
    func choiceStorage() {
        for choice in [LanguageModelChoice.appleIntelligence, .local("qwen3-4b"), .local("llama3.2-3b")] {
            #expect(LanguageModelChoice(storageValue: choice.storageValue) == choice)
        }
        #expect(LanguageModelChoice(storageValue: "local.") == nil)
        #expect(LanguageModelChoice(storageValue: "openai") == nil)
    }

    @Test("A model no longer in the catalog falls back to Apple Intelligence")
    func unknownModelFallsBack() throws {
        let provider = LanguageModelProvider(store: LanguageModelStore(directory: try temporaryDirectory()), choice: .local("gone-7b"))
        #expect(provider.engine == .appleIntelligence)
        provider.select(.local("qwen3-4b"))
        #expect(provider.engine.displayName == "Qwen3 4B")
        #expect(provider.engine.inputTokenBudget > LanguageModelEngine.appleIntelligence.inputTokenBudget)
    }

    @Test("A model counts as installed only for the revision of the catalog")
    func installedOnlyForPinnedRevision() throws {
        let store = LanguageModelStore(directory: try temporaryDirectory())
        let model = try #require(LocalLanguageModel.model(id: "qwen3-1.7b"))
        #expect(!store.isInstalled(model))
        let snapshot = try fakeDownload(of: model, in: store)
        try Data("0000000000000000000000000000000000000000\nsnapshot".utf8).write(to: store.folder(for: model).appending(path: ".notifyai-ready"))
        #expect(!store.isInstalled(model), "files of another revision must be downloaded again")
        try store.markReady(model, snapshot: snapshot)
        #expect(store.modelDirectory(for: model)?.lastPathComponent == "snapshot")
        try FileManager.default.removeItem(at: snapshot.appending(path: "config.json"))
        #expect(!store.isInstalled(model), "an incomplete folder is not installed")
        try store.deleteAll()
        #expect(!store.isInstalled(model))
    }

    @Test("A chosen model that is not downloaded is unavailable, with a reason")
    func notDownloadedIsUnavailable() throws {
        let provider = LanguageModelProvider(store: LanguageModelStore(directory: try temporaryDirectory()), choice: .local("qwen3-1.7b"))
        guard case .unavailable(let reason) = provider.availability(for: .german) else {
            Issue.record("expected unavailable")
            return
        }
        #expect(!reason.isEmpty)
    }

    @Test("In the background a downloaded model refuses requests, so the work waits")
    func backgroundRequiresForeground() async throws {
        guard LocalLanguageModel.isSupportedOnThisSystem else { return }
        let store = LanguageModelStore(directory: try temporaryDirectory())
        let model = try #require(LocalLanguageModel.model(id: "qwen3-1.7b"))
        try store.markReady(model, snapshot: try fakeDownload(of: model, in: store))
        let provider = LanguageModelProvider(store: store, choice: .local(model.id))
        provider.setInForeground(false)
        await #expect(throws: LocalModelError.requiresForeground) {
            try await provider.respond(instructions: "") { _ in 1 }
        }
    }

    @Test("Waiting for the foreground ends the summary instead of falling back to extraction")
    func requiresForegroundIsNotAFailure() async throws {
        let service = SummarizationService(
            languageModel: ForegroundOnlySummarizer(),
            fallback: ExtractiveSummarizer(),
            availability: { _ in .available }
        )
        await #expect(throws: LocalModelError.requiresForeground) {
            _ = try await service.summarize(Scripted.request(LocalLanguageModelIntegrationTests.meeting)) { _ in }
        }
    }

    @Test("Messages name the model that wrote the summary")
    func messagesNameTheModel() {
        var limitations = SummaryLimitations(modelName: "Qwen3 4B")
        limitations.excerptCount = 4
        limitations.failedExcerpts = 1
        #expect(limitations.messages.first?.contains("Qwen3 4B") == true)
    }

    /// A snapshot folder with a configuration, as a finished download leaves it.
    private func fakeDownload(of model: LocalLanguageModel, in store: LanguageModelStore) throws -> URL {
        let snapshot = store.folder(for: model).appending(path: "snapshot", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: snapshot.appending(path: "config.json"))
        return snapshot
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "LanguageModels-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// A summarizer whose model is only allowed in the foreground, and the app is not.
private struct ForegroundOnlySummarizer: Summarizer {
    func summarize(_ request: SummaryRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> NoteSummary {
        throw LocalModelError.requiresForeground
    }

    func digest(_ chapter: ChapterRequest) async throws -> ChapterDigest {
        throw LocalModelError.requiresForeground
    }

    func combine(_ chapters: [TimedDigest], request: SummaryRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> NoteSummary {
        throw LocalModelError.requiresForeground
    }

    func summarizeCollection(
        _ sources: [CollectionSource],
        request: SummaryRequest,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> NoteSummary {
        throw LocalModelError.requiresForeground
    }
}

enum LanguageModelFixtures {
    /// Whether the real-model tests are switched on.
    static var isEnabled: Bool {
        if ProcessInfo.processInfo.environment["NOTIFYAI_LANGUAGE_MODEL_FIXTURES"] != nil { return true }
        // The test host is sandboxed (its own home is the container), but may read any path.
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return false }
        let folder = URL(filePath: String(cString: home), directoryHint: .isDirectory)
            .appending(path: "Library/Caches/NotifyAILanguageModelFixtures", directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    /// In the test host's own caches, which it may write and which survive between runs.
    static var directory: URL {
        URL.cachesDirectory.appending(path: "NotifyAILanguageModelFixtures", directoryHint: .isDirectory)
    }

    /// A model of the catalog (by default the smallest), downloaded with the app's own code
    /// on first use.
    static func installedProvider(modelID: LocalLanguageModel.ID = "qwen3-1.7b") async throws -> LanguageModelProvider {
        let store = LanguageModelStore(directory: directory)
        let model = try #require(LocalLanguageModel.model(id: modelID))
        if !store.isInstalled(model) {
            try FileManager.default.createDirectory(at: store.folder(for: model), withIntermediateDirectories: true)
            let snapshot = try await HubDownload.fetch(model, into: store.folder(for: model)) { _ in }
            try store.markReady(model, snapshot: snapshot)
        }
        return LanguageModelProvider(store: store, choice: .local(model.id))
    }
}

@Suite(
    "Downloaded language model (real model)",
    .serialized,
    .enabled(if: LanguageModelFixtures.isEnabled && LocalLanguageModel.isSupportedOnThisSystem)
)
struct LocalLanguageModelIntegrationTests {
    static let meeting = """
    Ich: Gut, dann fangen wir an. Thema eins ist der Relaunch der Website für den Kunden Berger. \
    Andere: Das Budget liegt bei 18.000 Euro, das hat Frau Berger gestern bestätigt. \
    Ich: Und der Starttermin? Andere: Der Start ist für den 3. November geplant, die Abnahme eine Woche später. \
    Ich: Dann zum zweiten Punkt, der Personalplanung. Lisa übernimmt ab Montag das Design, Tom bleibt bei der Entwicklung. \
    Andere: Offen ist noch, wer die Texte schreibt. Das klären wir bis Freitag. \
    Ich: Letzter Punkt, das Hosting. Wir bleiben beim bisherigen Anbieter, der Vertrag wird um zwei Jahre verlängert.
    """

    @Test("A downloaded model writes the summary with title, overview and the course of the meeting")
    func summaryWithLocalModel() async throws {
        let provider = try await LanguageModelFixtures.installedProvider()
        #expect(provider.availability(for: .german) == .available)
        let service = SummarizationService(provider: provider)
        let clock = ContinuousClock()
        let start = clock.now
        let summary = try await service.summarize(Scripted.request(Self.meeting)) { _ in }
        // Attached to the result bundle, to read what the model wrote.
        Attachment.record(
            "\(clock.now - start)\n\(summary.suggestedTitle ?? "–")\n\(summary.overview)\n" + summary.outlineLines.joined(separator: "\n"),
            named: "summary.txt"
        )
        #expect(summary.source == .localModel)
        #expect(summary.modelName == "Qwen3 1.7B")
        #expect(summary.fallbackReason == nil)
        #expect(!(summary.suggestedTitle ?? "").isEmpty)
        #expect(!summary.overview.isEmpty)
        #expect(summary.outline.count >= 2)
        let everything = ([summary.overview] + summary.outlineLines).joined(separator: " ")
        #expect(everything.contains("18.000") || everything.contains("18000") || everything.contains("Budget"))
        await LanguageModelProvider.releaseMemory()
    }

    @Test("Headings of a template come back as one list each with a downloaded model")
    func templateSectionsWithLocalModel() async throws {
        let provider = try await LanguageModelFixtures.installedProvider()
        let headings = ["Budget", "Termine"]
        let sections = try await SystemLanguageModelResponder(provider: provider).respondSections(
            headings: headings,
            instructions: "Fill each list with what the text says about its heading. Leave a list empty when the text says nothing about it. Write in German.",
            prompt: "Text:\n\n\(Self.meeting)"
        )
        #expect(sections.count == headings.count)
        #expect(!sections[0].isEmpty)
        await LanguageModelProvider.releaseMemory()
    }

    @Test("\"Notizen fragen\" plans its search with a downloaded model")
    func assistantPlanWithLocalModel() async throws {
        let provider = try await LanguageModelFixtures.installedProvider()
        let plan = try await FoundationModelNoteAssistant(provider: provider)
            .plan(question: "Was hat Frau Berger zum Budget gesagt?", history: [], now: .now)
        #expect(!plan.searchQuery.isEmpty)
        await LanguageModelProvider.releaseMemory()
    }
}
