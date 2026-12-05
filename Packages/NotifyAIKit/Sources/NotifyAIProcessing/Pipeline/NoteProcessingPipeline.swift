//
//  NoteProcessingPipeline.swift
//  NotifyAIProcessing
//

import Foundation
import NotifyAICore
import NotifyAIPersistence
import NotifyAISupport

/// The steps a note goes through after recording or import:
/// transcription → cleanup → speakers → summary.
///
/// Every step saves its result before the next one starts, so an interrupted job continues
/// with the first missing step. Each step decides itself whether it has to run.
@MainActor
struct NoteProcessingPipeline {
    let transcription: TranscriptionStep
    let cleanup: CleanupStep
    let speakers: SpeakerStep
    let summary: SummaryStep
    var memory = ModelMemory.untouched

    func run(_ note: Note, options: ProcessingOptions, context: ProcessingContext) async throws {
        let signposter = Signposts.processing
        if transcription.needsToRun(for: note, options: options) {
            let interval = signposter.beginInterval("Transcribe file", "\(note.duration, format: .fixed(precision: 0)) s")
            defer { signposter.endInterval("Transcribe file", interval) }
            try await transcription.run(note, context: context)
        }

        guard note.kind.hasAudio ? note.hasTranscript : note.hasText else {
            throw ProcessingError.noSpeechDetected
        }

        if cleanup.needsToRun(for: note) {
            try await cleanup.run(note, context: context)
        }

        if speakers.needsToRun(for: note, options: options) {
            let interval = signposter.beginInterval("Identify speakers")
            defer { signposter.endInterval("Identify speakers", interval) }
            try await speakers.run(note, context: context)
        }

        if summary.needsToRun(for: note, options: options) {
            // The recognizer and the speaker models are done with this note; their memory
            // goes to the language model instead of waiting for their idle delay.
            await memory.releaseRecognitionModels()
            let interval = signposter.beginInterval("Summarize")
            defer { signposter.endInterval("Summarize", interval) }
            try await summary.run(note, options: options, context: context)
        }

        note.status = .ready
        note.statusMessage = nil
        try context.store.save()
        // Chapter digests were only needed until the summary was saved.
        await summary.digestStore.remove(noteID: context.noteID)
    }
}
