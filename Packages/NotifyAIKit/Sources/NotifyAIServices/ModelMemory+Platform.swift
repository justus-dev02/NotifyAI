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
    /// iPhone and iPad: the recognizer and the speaker models leave before every summary, and
    /// a downloaded language model leaves before every recording; the two never fit next to
    /// each other with room to spare. Mac: only a downloaded language model, which needs
    /// gigabytes, makes the recognizer leave early; Apple Intelligence runs outside the app.
    static func forThisPlatform(
        whisper: WhisperEngine,
        parakeet: ParakeetEngine,
        speakers: NeuralSpeakerDiarizer,
        languageModels: LanguageModelProvider
    ) -> ModelMemory {
        Self(
            releaseRecognitionModels: {
                #if os(macOS)
                guard languageModels.usesLocalModel else { return }
                #endif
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
