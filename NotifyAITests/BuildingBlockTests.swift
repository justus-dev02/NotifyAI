//
//  BuildingBlockTests.swift
//  NotifyAITests
//
//  Tests for the split-up building blocks: index persistence, pipeline steps,
//  recording collaborators and grouped settings. The dependency rules of the layers are
//  checked in ArchitectureTests.swift.
//

@testable import AudioCapture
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

// MARK: - Index persistence

/// Records what the search index writes, in order.
private actor RecordingIndexPersistence: KnowledgeIndexPersisting {
    enum Write: Equatable {
        case save(UUID)
        case remove(UUID)
    }

    private(set) var log: [Write] = []
    var saved: [UUID] {
        log.compactMap { if case .save(let id) = $0 { id } else { nil } }
    }

    func load() -> KnowledgeIndex { KnowledgeIndex() }
    func save(_ note: IndexedNote) { log.append(.save(note.id)) }
    func remove(_ noteIDs: [UUID]) { log += noteIDs.map(Write.remove) }
    func removeAll() {}
}

@Suite("Search index persistence")
@MainActor
struct KnowledgeIndexStoreTests {
    private func makeReadyNote(in store: NoteStore, title: String, text: String) throws -> Note {
        let note = Note(title: title, isTitleUserDefined: true, kind: .document, status: .ready, bodyText: text)
        try store.insert(note)
        return note
    }

    @Test("Only the entries of changed notes are written")
    func incrementalWrites() async throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let first = try makeReadyNote(in: store, title: "Budget", text: "Das Budget der Kampagne liegt bei 12.000 Euro.")
        let second = try makeReadyNote(in: store, title: "Statistik", text: "Die Varianz beschreibt die Streuung.")
        let persistence = RecordingIndexPersistence()
        let service = KnowledgeIndexService(store: store, embedder: SentenceEmbedder(), persistence: persistence)

        await service.refreshAndWait()
        #expect(Set(await persistence.saved) == [first.id, second.id])

        first.title = "Budget 2027"
        try store.save()
        await service.refreshAndWait()

        #expect(await persistence.saved.dropFirst(2) == [first.id])
        #expect(service.index.notes[first.id]?.title == "Budget 2027")
    }

    @Test("A deleted note's entry is removed after its save, never before")
    func writesKeepTheirOrder() async throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let note = try makeReadyNote(in: store, title: "Weg", text: "Ein Text über die Datenbank.")
        let persistence = RecordingIndexPersistence()
        let service = KnowledgeIndexService(store: store, embedder: SentenceEmbedder(), persistence: persistence)

        service.scheduleRefresh()
        try store.delete(note)
        await service.refreshAndWait()
        let log = await persistence.log
        if let save = log.firstIndex(of: .save(note.id)) {
            #expect(log.lastIndex(of: .remove(note.id)).map { $0 > save } == true)
        }
        #expect(service.index.notes[note.id] == nil)
    }

    @Test("A stored index is loaded again, deleted notes are removed from disk")
    func loadAndRemove() async throws {
        let locations = try StorageLocations.temporary()
        let store = try NoteStore(locations: locations, inMemory: true)
        let kept = try makeReadyNote(in: store, title: "Bleibt", text: "Ein Text über die Herbstkampagne.")
        let deleted = try makeReadyNote(in: store, title: "Weg", text: "Ein Text über die Datenbank.")
        let persistence = KnowledgeIndexStore(directory: locations.knowledgeIndexDirectory)
        let service = KnowledgeIndexService(store: store, embedder: SentenceEmbedder(), persistence: persistence)
        await service.refreshAndWait()

        service.remove([deleted.id])
        await service.waitForPendingWrites()
        let reloaded = await KnowledgeIndexStore(directory: locations.knowledgeIndexDirectory).load()
        #expect(Set(reloaded.notes.keys) == [kept.id])
    }

    @Test("A loaded index reads passage texts from their own file; a new version replaces the old file")
    func passageTextsOnDisk() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Index-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let builder = KnowledgeIndexBuilder(embedder: SentenceEmbedder())
        let first = builder.entry(for: IndexableNote(title: "Budget", bodyText: "Das Budget der Herbstkampagne liegt bei 12.000 Euro."))
        let store = KnowledgeIndexStore(directory: directory)
        await store.save(first)

        let loaded = try #require(await store.load().notes[first.id])
        #expect(loaded.passages.map(\.text) == first.passages.map(\.text))
        #expect(loaded.passages.contains { $0.text.contains("12.000 Euro") })
        let plist = try Data(contentsOf: directory.appending(path: "\(first.id.uuidString).plist"))
        #expect(!plist.contains(Data("Herbstkampagne liegt".utf8)))

        // The same note indexed again with other content: one texts file, the new one.
        let second = builder.entry(for: IndexableNote(id: first.id, title: "Budget", bodyText: "Das Budget wurde auf 15.000 Euro erhöht."))
        await store.save(second)
        let texts = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).filter { $0.hasSuffix(".texts") }
        #expect(texts.count == 1)
        #expect(try #require(await store.load().notes[first.id]).passages.contains { $0.text.contains("15.000 Euro") })

        // Without its texts an entry is not loaded, so the note is indexed again.
        for name in texts {
            try FileManager.default.removeItem(at: directory.appending(path: name))
        }
        #expect(await store.load().notes.isEmpty)
    }

    @Test("An index in an older format is discarded, the legacy file removed")
    func outdatedFormat() async throws {
        let locations = try StorageLocations.temporary()
        try Data("alt".utf8).write(to: locations.legacyKnowledgeIndexURL)
        let persistence = KnowledgeIndexStore(directory: locations.knowledgeIndexDirectory, legacyFile: locations.legacyKnowledgeIndexURL)
        let index = await persistence.load()
        #expect(index.notes.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: locations.legacyKnowledgeIndexURL.path(percentEncoded: false)))
    }

    @Test("Unchanged notes are not indexed again")
    func fingerprintSkipsUnchanged() async throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let note = try makeReadyNote(in: store, title: "A", text: "Text")
        let service = KnowledgeIndexService(store: store, embedder: SentenceEmbedder(), persistence: nil)
        await service.refreshAndWait()
        let revision = service.revision
        await service.refreshAndWait()
        #expect(service.revision == revision)

        note.isFavorite = true
        try store.save()
        await service.refreshAndWait()
        #expect(service.revision == revision + 1)
    }
}

// MARK: - Pipeline

@Suite("Processing pipeline steps")
@MainActor
struct PipelineStepTests {
    private let settings = makeIsolatedSettings()

    private func note(kind: NoteKind, transcript: Bool, summary: Bool) throws -> Note {
        let note = Note(title: "N", isTitleUserDefined: true, kind: kind, status: .queued)
        if transcript {
            let segments = [TranscriptSegment(start: 0, end: 1, text: "Hallo.")]
            note.setTranscript(encoded: try Transcript.encode(segments), plainText: "Hallo.", engine: .appleSpeech)
        }
        if summary {
            note.summary = NoteSummary(overview: "Kurz", source: .extractive)
        }
        return note
    }

    @Test("Each step runs only when its result is missing or forced")
    func stepSelection() throws {
        let engine = MockTranscriptionEngine(kind: .appleSpeech)
        let service = TranscriptionService(appleSpeech: engine, whisper: engine, parakeet: engine)
        let transcription = TranscriptionStep(transcription: service, settings: settings.transcription)
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let speakers = SpeakerStep(settings: settings.analysis, diarizer: SpeakerDiarizer(), profiles: VoiceProfiles(store: store))
        let summary = SummaryStep(
            summarization: SummarizationService(),
            digestStore: ChapterDigestStore(directory: nil),
            embedder: SentenceEmbedder(),
            templates: TemplateLookup(store: store)
        )

        let fresh = try note(kind: .recording, transcript: false, summary: false)
        #expect(transcription.needsToRun(for: fresh, options: ProcessingOptions()))
        #expect(summary.needsToRun(for: fresh, options: ProcessingOptions()))

        let done = try note(kind: .recording, transcript: true, summary: true)
        #expect(!transcription.needsToRun(for: done, options: ProcessingOptions()))
        #expect(!speakers.needsToRun(for: done, options: ProcessingOptions()))
        #expect(!summary.needsToRun(for: done, options: ProcessingOptions()))
        #expect(transcription.needsToRun(for: done, options: ProcessingOptions(forceTranscription: true)))
        #expect(summary.needsToRun(for: done, options: ProcessingOptions(forceSummary: true)))

        let document = try note(kind: .document, transcript: false, summary: false)
        #expect(!transcription.needsToRun(for: document, options: ProcessingOptions(forceTranscription: true)))
        #expect(!speakers.needsToRun(for: document, options: ProcessingOptions()))
    }

    @Test("Jobs map to the right options")
    func jobOptions() {
        let id = UUID()
        #expect(ProcessingCoordinator.Job.process(id).options == ProcessingOptions())
        #expect(ProcessingCoordinator.Job.retranscribe(id).options == ProcessingOptions(forceTranscription: true, forceSummary: true))
        #expect(ProcessingCoordinator.Job.resummarize(id).options == ProcessingOptions(forceSummary: true))
    }
}

// MARK: - Recording collaborators

@Suite("Recording building blocks")
@MainActor
struct RecordingPartsTests {
    @Test("The meter keeps a fixed-length level history")
    func meter() {
        let meter = RecordingMeter()
        meter.record(AudioLevel(rms: 0.3, systemRMS: 0.1, recordedTime: 1.5, hasReceivedSystemAudio: true))
        #expect(meter.elapsed == 1.5)
        #expect(meter.levels.count == RecordingMeter.historyLength)
        #expect(meter.levels.last == RecordingMeter.meterValue(0.3))
        #expect(meter.systemLevels.last == RecordingMeter.meterValue(0.1))
        #expect(meter.hasReceivedSystemAudio)
        meter.reset()
        #expect(meter.elapsed == 0)
        #expect(!meter.hasReceivedSystemAudio)
    }

    @Test("A live transcript whose engine cannot start reports why")
    func unavailableLiveTranscript() async throws {
        let feed = LiveTranscriptFeed()
        feed.start(
            engine: MockTranscriptionEngine(kind: .appleSpeech),
            kind: .appleSpeech,
            options: TranscriptionOptions(language: .german, whisperModel: .recommended)
        )
        #expect(feed.state == .preparing)
        await waitUntil { feed.state != .preparing }
        guard case .unavailable = feed.state else {
            Issue.record("Expected an unavailable live transcript, got \(feed.state)")
            return
        }
        #expect(await feed.finish().isEmpty)
    }

    @Test("A new recording note carries title, participants and source")
    func noteWriter() throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        var draft = RecordingController.Draft()
        draft.title = "  Weekly  "
        draft.participants = "Anna, , Ben"
        let note = RecordingNoteWriter(store: store).makeNote(
            draft: draft,
            configuration: CaptureConfiguration(source: .microphoneAndSystemAudio, systemAudioTarget: .app(bundleID: "us.zoom.xos", name: "Zoom")),
            language: .german
        )
        #expect(note.title == "Weekly")
        #expect(note.isTitleUserDefined)
        #expect(note.participants == ["Anna", "Ben"])
        #expect(note.audioSource == .microphoneAndSystemAudio)
        #expect(note.sourceAppName == "Zoom")
        #expect(note.audioFileName == NoteStore.recordingFileName(for: note.id))
    }
}

// MARK: - Settings groups

@Suite("Grouped settings")
@MainActor
struct GroupedSettingsTests {
    @Test("Groups keep the stored keys, so existing preferences survive the split")
    func existingKeys() throws {
        let suiteName = "NotifyAITests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // Values as the single settings object stored them before.
        defaults.set("whisper", forKey: "transcription.engine")
        defaults.set(true, forKey: "privacy.appLock")
        defaults.set("menuBar", forKey: "app.presence")
        defaults.set(false, forKey: "processing.speakersFromAudioSource")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.transcription.engine == .whisper)
        #expect(settings.privacy.appLockEnabled)
        #expect(settings.general.appPresence == .menuBar)
        #expect(!settings.analysis.speakersFromAudioSource)
    }
}
