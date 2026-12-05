//
//  RecordingControllerTests.swift
//  NotifyAITests
//
//  The recording's state machine, with fakes for everything that touches hardware or the
//  system (`RecordingPorts.swift`): starting, pausing, interruptions, device failures, a
//  full disk, stopping and discarding.
//

import AudioCapture
import Foundation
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
import SwiftData
import Testing

// MARK: - Fakes

/// Records what the controller asks of the recorder and lets the test emit capture events.
@MainActor
private final class FakeRecorder: AudioRecording {
    enum Call: Equatable {
        case start(RecordingAudioSource)
        case pause
        case resume
        case stop
        case reducedLevels(Bool)
        case stopStreaming
    }

    private(set) var calls: [Call] = []
    var recordedTime: TimeInterval = 0
    /// Thrown by the next `resume()`.
    var resumeError: (any Error)?
    private var events: AsyncStream<CaptureEvent>.Continuation?
    private var levels: AsyncStream<AudioLevel>.Continuation?

    func start(writingTo url: URL, configuration: CaptureConfiguration, streamsAudio: Bool) async throws -> AudioCaptureStreams {
        calls.append(.start(configuration.source))
        let (levelStream, levels) = AsyncStream.makeStream(of: AudioLevel.self)
        let (eventStream, events) = AsyncStream.makeStream(of: CaptureEvent.self)
        self.levels = levels
        self.events = events
        return AudioCaptureStreams(chunks: nil, levels: levelStream, events: eventStream)
    }

    func pause() {
        calls.append(.pause)
    }

    func resume() async throws {
        calls.append(.resume)
        if let resumeError {
            self.resumeError = nil
            throw resumeError
        }
    }

    func stop() async -> RecordingResult {
        calls.append(.stop)
        events?.finish()
        levels?.finish()
        return RecordingResult(duration: recordedTime)
    }

    func setReducedLevelUpdates(_ reduced: Bool) {
        calls.append(.reducedLevels(reduced))
    }

    func stopStreamingAudio() {
        calls.append(.stopStreaming)
    }

    /// Delivers a capture event as the real capture would, from its stream.
    func emit(_ event: CaptureEvent) {
        events?.yield(event)
    }
}

private struct FakeMicrophone: MicrophoneAccess {
    let isAllowed: Bool

    func requestAccess() async -> Bool {
        isAllowed
    }
}

@MainActor
private final class FakeSystemActivity: SystemActivityControlling {
    let willSleep = EventChannel<Void>()
    private(set) var isRecordingActivityActive = false

    func beginRecordingActivity() {
        isRecordingActivityActive = true
    }

    func endRecordingActivity() {
        isRecordingActivityActive = false
    }
}

@MainActor
private final class FakeActivity: RecordingActivityPresenting {
    private(set) var title: String?
    private(set) var updates: [Bool] = []
    private(set) var isEnded = false

    func start(title: String) {
        self.title = title
    }

    func update(isPaused: Bool, elapsed: TimeInterval) {
        updates.append(isPaused)
    }

    func end() {
        isEnded = true
    }
}

/// A controller with fakes, an in-memory store and a processing queue with mock engines.
@MainActor
private struct Harness {
    let store: NoteStore
    let processing: ProcessingCoordinator
    let audioSession = AudioSessionController()
    let recorder = FakeRecorder()
    let system = FakeSystemActivity()
    let activity = FakeActivity()
    let controller: RecordingController

    init(microphoneAllowed: Bool = true) throws {
        store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let settings = makeIsolatedSettings()
        settings.transcription.liveTranscription = false
        let engine = MockTranscriptionEngine(kind: .appleSpeech)
        let transcription = TranscriptionService(appleSpeech: engine, whisper: engine, parakeet: engine)
        let summarizer = MockSummarizer()
        processing = ProcessingCoordinator(
            store: store,
            settings: settings,
            transcription: transcription,
            summarization: SummarizationService(languageModel: summarizer, fallback: summarizer, availability: { _ in .available }),
            diarizer: SpeakerDiarizer()
        )
        controller = RecordingController(
            store: store,
            settings: settings,
            transcription: transcription,
            processing: processing,
            audioSession: audioSession,
            devices: RecordingController.Devices(
                recorder: recorder,
                microphone: FakeMicrophone(isAllowed: microphoneAllowed),
                system: system,
                activity: activity
            )
        )
        controller.draft.title = "Weekly"
        controller.draft.consentConfirmed = true
    }

    /// Starts a recording and returns its note.
    func startRecording() async throws -> Note {
        await controller.start()
        #expect(controller.phase == .recording)
        return try #require(store.fetch(FetchDescriptor<Note>()).first)
    }
}

// MARK: - Tests

@Suite("Recording controller", .timeLimit(.minutes(1)))
@MainActor
struct RecordingControllerTests {
    @Test("Starting creates the note, records into it and keeps the system awake")
    func start() async throws {
        let harness = try Harness()
        let note = try await harness.startRecording()

        #expect(note.title == "Weekly")
        #expect(note.status == .recording)
        #expect(harness.recorder.calls.first == .start(.microphone))
        #expect(harness.system.isRecordingActivityActive)
        #expect(harness.activity.title == "Weekly")
        // Queued processing waits while recording.
        #expect(harness.processing.isPaused)
    }

    @Test("A recording needs consent")
    func consentIsRequired() async throws {
        let harness = try Harness()
        harness.controller.draft.consentConfirmed = false
        #expect(!harness.controller.canStart)
        await harness.controller.start()
        #expect(harness.controller.phase == .idle)
        #expect(harness.recorder.calls.isEmpty)
    }

    @Test("Without microphone access nothing is recorded and the user learns why")
    func microphoneDenied() async throws {
        let harness = try Harness(microphoneAllowed: false)
        await harness.controller.start()

        #expect(harness.controller.phase == .idle)
        #expect(harness.controller.errorMessage == RecordingError.microphoneAccessDenied.localizedDescription)
        #expect(harness.recorder.calls.isEmpty)
        #expect(harness.store.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    @Test("Pausing and resuming at the user's request")
    func pauseAndResume() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()

        await harness.controller.togglePause()
        #expect(harness.controller.phase == .paused)
        #expect(harness.recorder.calls.last == .pause)
        #expect(harness.activity.updates.last == true)

        await harness.controller.togglePause()
        #expect(harness.controller.phase == .recording)
        #expect(harness.recorder.calls.last == .resume)
        #expect(harness.activity.updates.last == false)
    }

    @Test("A device that cannot be restarted keeps the recording paused and says why")
    func resumeFails() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()
        await harness.controller.togglePause()
        harness.recorder.resumeError = TestError()

        await harness.controller.togglePause()
        #expect(harness.controller.phase == .paused)
        #expect(harness.controller.errorMessage == "Testfehler")
    }

    @Test("An interruption pauses the recording and its end resumes it")
    func interruption() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()

        harness.audioSession.interruptions.send(.began)
        #expect(harness.controller.phase == .paused)
        #expect(harness.controller.pauseReason == .systemInterruption)

        harness.audioSession.interruptions.send(.ended(shouldResume: true))
        await waitUntil { harness.controller.phase == .recording }
        #expect(harness.controller.pauseReason == nil)
    }

    @Test("A pause the user chose survives the end of an interruption")
    func userPauseWins() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()
        await harness.controller.togglePause()

        harness.audioSession.interruptions.send(.began)
        harness.audioSession.interruptions.send(.ended(shouldResume: true))
        #expect(harness.controller.phase == .paused)
        #expect(!harness.recorder.calls.contains(.resume))
    }

    @Test("The system going to sleep pauses the recording")
    func systemSleep() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()

        harness.system.willSleep.send(())
        #expect(harness.controller.phase == .paused)
        #expect(harness.controller.pauseReason == .systemSleep)
    }

    @Test("A failed audio device pauses the recording with the reason")
    func deviceFailure() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()

        harness.recorder.emit(.inputFailed("USB-Mikrofon getrennt"))
        await waitUntil { harness.controller.pauseReason != nil }
        #expect(harness.controller.phase == .paused)
        #expect(harness.controller.pauseReason == .deviceUnavailable("USB-Mikrofon getrennt"))
    }

    @Test("An almost full disk stops the recording, keeps it and reports why")
    func lowDiskSpace() async throws {
        let harness = try Harness()
        let note = try await harness.startRecording()
        harness.recorder.recordedTime = 90

        let event = await nextEvent(of: harness.controller.events) {
            harness.recorder.emit(.lowDiskSpace(availableBytes: 10_000_000))
        }
        #expect(event == .stoppedAutomatically(noteID: note.id, reason: .lowDiskSpace(availableBytes: 10_000_000)))
        #expect(harness.controller.phase == .idle)
        #expect(harness.controller.automaticallyStoppedNoteID == note.id)
        #expect(note.duration == 90)
        #expect(harness.activity.isEnded)
        #expect(!harness.system.isRecordingActivityActive)
    }

    @Test("Markers are saved at once, stopping hands the note to processing")
    func markersAndStop() async throws {
        let harness = try Harness()
        let note = try await harness.startRecording()
        harness.recorder.recordedTime = 12
        harness.controller.addMarker()
        #expect(note.markers.map(\.time) == [12])

        harness.recorder.recordedTime = 30
        let stoppedID = await harness.controller.stop()
        #expect(stoppedID == note.id)
        #expect(harness.controller.phase == .idle)
        #expect(note.duration == 30)
        #expect(note.status != .recording)
        #expect(!harness.processing.isPaused)
        #expect(harness.activity.isEnded)
        #expect(!harness.system.isRecordingActivityActive)
        // The form is empty for the next recording.
        #expect(harness.controller.draft == RecordingController.Draft())
    }

    @Test("Discarding stops and deletes the recording")
    func discard() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()

        await harness.controller.discard()
        #expect(harness.controller.phase == .idle)
        #expect(harness.store.fetch(FetchDescriptor<Note>()).isEmpty)
        #expect(harness.recorder.calls.last == .stop)
        #expect(!harness.processing.isPaused)
    }

    // MARK: Notes during the recording

    @Test("Notes can be written while recording or paused, and only then")
    func notesAreEditableWhileActive() async throws {
        let harness = try Harness()
        #expect(!harness.controller.canEditNotes)
        _ = try await harness.startRecording()
        #expect(harness.controller.canEditNotes)
        await harness.controller.togglePause()
        #expect(harness.controller.phase == .paused)
        #expect(harness.controller.canEditNotes)
        _ = await harness.controller.stop()
        #expect(!harness.controller.canEditNotes)
    }

    @Test("A note carries the moment the user began writing it")
    func notesCarryTheirMoment() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()

        harness.recorder.recordedTime = 75
        harness.controller.noteDraft = "B"
        #expect(harness.controller.noteDraftTime == 75)
        // Typing on does not move the moment.
        harness.recorder.recordedTime = 82
        harness.controller.noteDraft = "Budget klären"
        harness.controller.addLiveNote()

        let note = try #require(harness.controller.liveNoteEntries.first)
        #expect(note.time == 75)
        #expect(note.text == "Budget klären")
        #expect(harness.controller.noteDraft.isEmpty)
        #expect(harness.controller.noteDraftTime == nil)
        #expect(harness.controller.liveNotes == "[01:15] Budget klären")
    }

    @Test("Empty notes are not added, and a line break inside a note becomes a space")
    func noteTextIsCleaned() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()

        harness.controller.noteDraft = "   "
        #expect(harness.controller.noteDraftTime == nil)
        harness.controller.addLiveNote()
        #expect(harness.controller.liveNoteEntries.isEmpty)

        harness.controller.noteDraft = "Angebot\nan Frau Berger"
        harness.controller.addLiveNote()
        #expect(harness.controller.liveNoteEntries.map(\.text) == ["Angebot an Frau Berger"])
    }

    @Test("Notes can be changed and removed while recording")
    func notesAreEditable() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()
        harness.controller.noteDraft = "Erste"
        harness.controller.addLiveNote()
        harness.controller.noteDraft = "Zweite"
        harness.controller.addLiveNote()
        let first = harness.controller.liveNoteEntries[0]
        let second = harness.controller.liveNoteEntries[1]

        harness.controller.updateLiveNote(id: first.id, text: "Erste, korrigiert")
        #expect(harness.controller.liveNoteEntries.map(\.text) == ["Erste, korrigiert", "Zweite"])
        // Clearing a note's text removes it.
        harness.controller.updateLiveNote(id: second.id, text: " ")
        #expect(harness.controller.liveNoteEntries.map(\.id) == [first.id])
        harness.controller.removeLiveNote(id: first.id)
        #expect(harness.controller.liveNoteEntries.isEmpty)
    }

    @Test("Notes are saved into the note a moment later, without counting as a content change")
    func notesAreSavedWhileTyping() async throws {
        let harness = try Harness()
        let note = try await harness.startRecording()
        let revision = note.contentRevision
        #expect(note.userNotes.isEmpty)

        harness.recorder.recordedTime = 5
        harness.controller.noteDraft = "Budget klären"
        harness.controller.addLiveNote()
        harness.recorder.recordedTime = 64
        // The note being typed is saved too, so a crash keeps it.
        harness.controller.noteDraft = "Angebot schicken"
        // Not at once: typing does not write on every key.
        #expect(note.userNotes.isEmpty)
        await waitUntil { note.userNotes == "[00:05] Budget klären\n[01:04] Angebot schicken" }
        #expect(note.contentRevision == revision)
    }

    @Test("Stopping keeps what was typed last and counts it as part of the note's content")
    func notesSurviveStop() async throws {
        let harness = try Harness()
        let note = try await harness.startRecording()
        let revision = note.contentRevision

        // Typed just before stopping, without adding it: the save a moment later never ran.
        harness.recorder.recordedTime = 30
        harness.controller.noteDraft = "Rückruf bis Freitag"
        #expect(note.userNotes.isEmpty)
        let stoppedID = await harness.controller.stop()

        #expect(stoppedID == note.id)
        #expect(note.userNotes == "[00:30] Rückruf bis Freitag")
        #expect(note.contentRevision > revision)
        // The next recording starts with empty notes.
        #expect(harness.controller.liveNotes.isEmpty)
        #expect(harness.controller.noteDraft.isEmpty)
    }

    @Test("Notes written before pausing are in the note when the recording ends")
    func notesAcrossPause() async throws {
        let harness = try Harness()
        let note = try await harness.startRecording()
        harness.recorder.recordedTime = 10
        harness.controller.noteDraft = "Vor der Pause"
        harness.controller.addLiveNote()
        await harness.controller.togglePause()
        harness.recorder.recordedTime = 20
        harness.controller.noteDraft = "In der Pause"
        harness.controller.addLiveNote()
        await harness.controller.togglePause()
        _ = await harness.controller.stop()
        #expect(note.userNotes == "[00:10] Vor der Pause\n[00:20] In der Pause")
        #expect(UserNotes.lines(of: note.userNotes) == ["Vor der Pause", "In der Pause"])
    }

    @Test("Discarding the recording discards its notes")
    func notesAreDiscarded() async throws {
        let harness = try Harness()
        _ = try await harness.startRecording()
        harness.controller.noteDraft = "Nicht aufheben"
        harness.controller.addLiveNote()
        await harness.controller.discard()
        #expect(harness.controller.liveNotes.isEmpty)
        #expect(harness.controller.liveNoteEntries.isEmpty)
        #expect(harness.store.fetch(FetchDescriptor<Note>()).isEmpty)
    }
}
