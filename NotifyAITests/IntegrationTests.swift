//
//  IntegrationTests.swift
//  NotifyAITests
//
//  Obsidian folder: what is written, replaced and reported.
//

import Foundation
@testable import NotifyAI
@testable import NotifyAIAudio
@testable import NotifyAICore
@testable import NotifyAIExport
@testable import NotifyAIIntegrations
@testable import NotifyAIKnowledge
@testable import NotifyAILibrary
@testable import NotifyAINeuralModels
@testable import NotifyAIPersistence
@testable import NotifyAIProcessing
@testable import NotifyAIRecording
@testable import NotifyAIServices
@testable import NotifyAISettings
@testable import NotifyAISpeakers
@testable import NotifyAISummarization
@testable import NotifyAISupport
@testable import NotifyAITranscription
import Testing

@Suite("Obsidian folder")
struct ObsidianExportTests {
    @Test("Front matter, then the Markdown; exporting again replaces the same file, also renamed")
    func exportAndReplace() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Vault-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var snapshot = ExportFixture.snapshot
        snapshot.keywords = ["Website Relaunch", "2026"]

        let file = try ObsidianExporter().export(snapshot, options: .init(), to: folder)
        let date = snapshot.createdAt.formatted(.iso8601.year().month().day())
        #expect(file.lastPathComponent == "\(date) Weekly- Relaunch.md")
        let content = try String(contentsOf: file, encoding: .utf8)
        #expect(content.hasPrefix("---\ntitle: \"Weekly: Relaunch\"\n"))
        #expect(content.contains("participants:\n  - \"Anna\"\n  - \"Eddy\""))
        // Tags without spaces; a purely numeric keyword is no tag.
        #expect(content.contains("tags:\n  - notifyai\n  - website-relaunch\n"))
        #expect(!content.contains("  - 2026"))
        #expect(content.contains("notifyai-id: \(snapshot.id.uuidString)\n---\n# Weekly: Relaunch"))

        // The user renamed the file in Obsidian; the next export finds it by its id.
        let renamed = folder.appending(path: "Relaunch Meeting.md")
        try FileManager.default.moveItem(at: file, to: renamed)
        snapshot.title = "Weekly: Relaunch (korrigiert)"
        let again = try ObsidianExporter().export(snapshot, options: .init(), to: folder)
        #expect(again.lastPathComponent == "Relaunch Meeting.md")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count == 1)
        #expect(try String(contentsOf: again, encoding: .utf8).contains("(korrigiert)"))

        // Another note with the same title gets its own, numbered file.
        var other = ExportFixture.snapshot
        other.id = UUID()
        _ = try ObsidianExporter().export(other, options: .init(), to: folder)
        let third = try ObsidianExporter().export({ var copy = other; copy.id = UUID(); return copy }(), options: .init(), to: folder)
        #expect(third.lastPathComponent == "\(date) Weekly- Relaunch 2.md")
    }
}

@Suite("Automatic exports")
@MainActor
struct AutomaticExportTests {
    @Test("Ready notes go to the automatic Obsidian folder; failures are reported")
    func failure() async throws {
        let fixture = try IntegrationFixture()
        // A bookmark that leads nowhere, like a vault that was deleted.
        fixture.settings.obsidianBookmark = Data("kein Lesezeichen".utf8)
        fixture.settings.obsidianAutomatic = true
        let note = try fixture.note(segments: 3)

        let event = await nextEvent(of: fixture.service.events) {
            fixture.processing.events.send(.noteReady(noteID: note.id))
        }
        guard case .failed(let target, let noteID, let message) = event else {
            Issue.record("Expected a failure, got \(event)")
            return
        }
        #expect(target == .obsidian)
        #expect(noteID == note.id)
        #expect(message == IntegrationError.folderUnavailable.localizedDescription)
    }
}

/// A service with its own in-memory store.
@MainActor
struct IntegrationFixture {
    let service: IntegrationService
    let store: NoteStore
    let processing: ProcessingCoordinator
    let settings: IntegrationSettings

    init() throws {
        store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let appSettings = makeIsolatedSettings()
        settings = appSettings.integrations
        let engine = MockTranscriptionEngine(kind: .appleSpeech)
        processing = ProcessingCoordinator(
            store: store,
            settings: appSettings,
            transcription: TranscriptionService(appleSpeech: engine, whisper: engine, parakeet: engine),
            summarization: SummarizationService(languageModel: MockSummarizer(), fallback: MockSummarizer(), availability: { _ in .available }),
            diarizer: SpeakerDiarizer()
        )
        service = IntegrationService(store: store, settings: settings, processing: processing)
    }

    func note(segments count: Int) throws -> Note {
        let note = Note(title: "Weekly", isTitleUserDefined: true, kind: .recording, status: .ready)
        let segments = (0..<count).map { TranscriptSegment(start: Double($0), end: Double($0) + 0.9, text: "Satz \($0).") }
        note.setTranscript(encoded: try Transcript.encode(segments), plainText: Transcript.plainText(of: segments), engine: .whisper)
        note.summary = NoteSummary(overview: "Überblick", keyPoints: ["Punkt"], source: .appleIntelligence)
        try store.insert(note)
        return note
    }
}
