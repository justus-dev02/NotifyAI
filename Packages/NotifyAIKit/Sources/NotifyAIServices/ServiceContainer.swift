//
//  ServiceContainer.swift
//  NotifyAIServices
//

import Foundation
import NotifyAIAudio
import NotifyAICore
import NotifyAIIntegrations
import NotifyAIKnowledge
import NotifyAILanguageModels
import NotifyAILibrary
import NotifyAINeuralModels
import NotifyAIPersistence
import NotifyAIProcessing
import NotifyAIRecording
import NotifyAISettings
import NotifyAISpeakers
import NotifyAISummarization
import NotifyAISupport
import NotifyAITranscription
import Observation

/// Creates every service once and wires their dependencies.
///
/// The services' initializers are `package`: the app cannot build a second
/// store or a processing queue next to the real one, it receives exactly this graph. What
/// only the app can provide (presenting a recording outside the app needs ActivityKit and the
/// widget's attributes) is passed in as a protocol.
///
/// Services find out about each other's changes through events (`NoteStore.events`,
/// `ProcessingCoordinator.events`, …), not through callbacks set here, so each service shows
/// in its own initializer what it listens to.
@MainActor
public final class ServiceContainer {
    public let settings: AppSettings
    public let store: NoteStore
    public let processing: ProcessingCoordinator
    public let recording: RecordingController
    public let whisperModels: WhisperModelManager
    public let neuralModels: NeuralModelManager
    /// Downloads of the language models from Hugging Face; its provider answers the requests.
    public let languageModels: LanguageModelManager
    public let speakers: SpeakerDirectory
    public let transcriptEditor: TranscriptEditor
    public let templates: SummaryTemplates
    public let integrations: IntegrationService
    public let appLock: AppLock
    public let audioSession: AudioSessionController
    public let importer: ImportService
    public let knowledge: KnowledgeIndexService
    public let chat: NoteChatModel
    public let library: NoteLibrary
    public let labels: NoteLabels
    public let collections: NoteCollections
    public let storage: StorageMaintenance

    /// - Parameters:
    ///   - inMemory: Keeps notes, chapter digests and the search index in memory (tests).
    ///   - recordingActivity: Shows a running recording outside the app; `nil` where the
    ///     platform has no such presentation.
    public init(
        settings: AppSettings,
        locations: StorageLocations,
        inMemory: Bool = false,
        recordingActivity: (any RecordingActivityPresenting)?
    ) throws {
        self.settings = settings
        store = try NoteStore(locations: locations, inMemory: inMemory)
        audioSession = AudioSessionController()

        let modelStore = WhisperModelStore(downloadBase: locations.whisperModelsDirectory)
        let whisperEngine = WhisperEngine(modelStore: modelStore)
        let neuralStore = NeuralModelStore(downloadBase: locations.neuralModelsDirectory)
        let parakeetEngine = ParakeetEngine(store: neuralStore)
        let speakerDetection = SpeakerDetection(neural: NeuralSpeakerDiarizer(store: neuralStore))
        let transcription = TranscriptionService(appleSpeech: AppleSpeechEngine(), whisper: whisperEngine, parakeet: parakeetEngine)
        whisperModels = WhisperModelManager(store: modelStore, usage: whisperEngine)
        neuralModels = NeuralModelManager(store: neuralStore, usages: [parakeetEngine, speakerDetection.neural])

        languageModels = Self.makeLanguageModels(settings: settings, locations: locations)
        let languageModelProvider = languageModels.provider
        let summarization = SummarizationService(provider: languageModelProvider)
        let digestStore = ChapterDigestStore(directory: inMemory ? nil : locations.processingDirectory)
        let memory = ModelMemory.forThisPlatform(
            whisper: whisperEngine,
            parakeet: parakeetEngine,
            speakers: speakerDetection.neural,
            languageModels: languageModelProvider
        )
        processing = ProcessingCoordinator(
            store: store, settings: settings, transcription: transcription, summarization: summarization,
            diarizer: speakerDetection, embedder: SentenceEmbedder(), digestStore: digestStore, memory: memory
        )
        knowledge = Self.makeKnowledge(store: store, settings: settings, locations: locations, inMemory: inMemory)
        chat = NoteChatModel(
            knowledge: knowledge,
            settings: settings,
            assistant: FoundationModelNoteAssistant(provider: languageModelProvider),
            availability: languageModelProvider.availability(for:)
        )
        recording = RecordingController(
            store: store,
            settings: settings,
            transcription: transcription,
            processing: processing,
            audioSession: audioSession,
            devices: RecordingController.Devices(
                recorder: AudioRecorder(),
                microphone: SystemMicrophoneAccess(),
                system: SystemActivity(),
                activity: recordingActivity
            ),
            liveChapters: LiveChapterSummarizer(summarization: summarization, store: digestStore)
        )
        speakers = SpeakerDirectory(store: store, detection: speakerDetection)
        transcriptEditor = TranscriptEditor(store: store)
        templates = SummaryTemplates(store: store, processing: processing, settings: settings.analysis)
        let integrationState = inMemory ? nil : locations.integrationStateURL
        integrations = IntegrationService(store: store, settings: settings.integrations, processing: processing, stateURL: integrationState)
        importer = ImportService(store: store, settings: settings, processing: processing)
        library = NoteLibrary(store: store, processing: processing)
        labels = NoteLabels(store: store)
        collections = NoteCollections(store: store, processing: processing)
        storage = StorageMaintenance(locations: locations, settings: settings, library: library)
        appLock = AppLock(settings: settings.privacy)
        storage.applyBackupPreference()
        followLanguageModelChoice()
    }

    /// The downloads of the language models and the provider that answers with the chosen one.
    private static func makeLanguageModels(settings: AppSettings, locations: StorageLocations) -> LanguageModelManager {
        LanguageModelManager(provider: LanguageModelProvider(
            store: LanguageModelStore(directory: locations.languageModelsDirectory),
            choice: settings.analysis.languageModel
        ))
    }

    /// Passes the chosen language model to the provider whenever the setting changes.
    private func followLanguageModelChoice() {
        withObservationTracking {
            languageModels.provider.select(settings.analysis.languageModel)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followLanguageModelChoice() }
        }
    }

    /// The search index. Search and related notes use the search's own model, which the
    /// app ships (ml/README.md), and Apple's contextual model for scripts it does not cover.
    /// A model in `searchModelDirectory` is used instead (ml/install_model.sh --app). The summary's evidence links keep the
    /// sentence embeddings their thresholds were measured with.
    private static func makeKnowledge(
        store: NoteStore, settings: AppSettings, locations: StorageLocations, inMemory: Bool
    ) -> KnowledgeIndexService {
        let contextual = ContextualSentenceEmbedder(fallback: SentenceEmbedder())
        let embedder: any SentenceEmbedding = (try? CoreMLSentenceEmbedder(directory: locations.searchModelDirectory, fallback: contextual))
            ?? CoreMLSentenceEmbedder.bundled(fallback: contextual)
            ?? contextual
        return KnowledgeIndexService(
            store: store,
            embedder: embedder,
            persistence: inMemory ? nil : KnowledgeIndexStore(
                directory: locations.knowledgeIndexDirectory,
                legacyFile: locations.legacyKnowledgeIndexURL
            ),
            learning: RelevanceLearning(fileURL: inMemory ? nil : locations.relevanceLearningURL, privacy: settings.privacy)
        )
    }

    /// Starts the work that runs without the user: interrupted processing continues, old
    /// recordings lose their audio as the user chose, the search index and the task board
    /// catch up. Called once, when the first window appears.
    public func start() async {
        processing.resumePendingWork()
        storage.applyAudioRetention()
        knowledge.scheduleRefresh()
        await whisperModels.refresh()
        await neuralModels.refresh()
        await languageModels.refresh()
    }
}
