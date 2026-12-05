//
//  ModelMemory.swift
//  NotifyAIProcessing
//

import Foundation

/// Frees the memory of models that the next piece of work does not need.
///
/// The recognizer (Whisper, Parakeet) and the speaker models stay loaded for 20 seconds after
/// their last use, so the processing after a recording does not load them again. Right after
/// them, though, the summary runs, and with a downloaded language model it keeps 1–4 GB of
/// weights plus the context of every request in memory. On an iPhone both together come close to the app's
/// memory limit: iOS ends the app, or the memory-pressure handlers unload models in the middle
/// of the work. So the pipeline releases the recognition models before it summarizes, and a
/// recording releases the language model before it starts.
///
/// The decisions what to release on which device are made where the models are built
/// (`ServiceContainer`); the processing only says when.
package struct ModelMemory: Sendable {
    /// Releases the speech recognition and speaker models that nothing uses right now.
    var releaseRecognitionModels: @Sendable () async -> Void
    /// Releases the weights of a downloaded language model.
    var releaseLanguageModel: @Sendable () async -> Void

    package init(
        releaseRecognitionModels: @escaping @Sendable () async -> Void,
        releaseLanguageModel: @escaping @Sendable () async -> Void
    ) {
        self.releaseRecognitionModels = releaseRecognitionModels
        self.releaseLanguageModel = releaseLanguageModel
    }

    /// Releases nothing; the models unload themselves after their idle delay (tests).
    package static let untouched = Self(releaseRecognitionModels: {}, releaseLanguageModel: {})
}
