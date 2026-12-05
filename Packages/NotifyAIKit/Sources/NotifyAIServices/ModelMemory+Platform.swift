//
//  ModelMemory+Platform.swift
//  NotifyAIServices
//

import Foundation
import NotifyAILanguageModels
import NotifyAIProcessing
import NotifyAISpeakers
import NotifyAITranscription

extension ModelMemory {
    /// When the processing frees which model's memory.
    ///
    /// The recognizer and the speaker models leave before every summary, on every device: the
    /// note no longer needs them, and nothing should wait for their idle delay. On iPhone and
    /// iPad a downloaded language model also leaves before every recording; the two never fit
    /// next to each other with room to spare.
    static func forThisPlatform(
        whisper: WhisperEngine,
        parakeet: ParakeetEngine,
        speakers: NeuralSpeakerDiarizer,
        languageModels: LanguageModelProvider
    ) -> ModelMemory {
        Self(
            releaseRecognitionModels: {
                let reason = "the summary needs the memory"
                await whisper.releaseIfIdle(reason: reason)
                await parakeet.releaseIfIdle(reason: reason)
                await speakers.releaseIfIdle(reason: reason)
            },
            releaseLanguageModel: {
                #if os(iOS)
                await languageModels.releaseLocalModelMemory()
                #endif
            }
        )
    }
}
