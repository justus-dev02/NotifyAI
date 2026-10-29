//
//  TextTranslator.swift
//  NotifyAISupport
//

import Foundation
import OSLog
import Translation

/// Translates short texts such as a question into another language.
package protocol TextTranslating: Sendable {
    /// `text` in `target`, or `nil` if the device cannot translate between the languages.
    func translate(_ text: String, from source: String, to target: String) async -> String?
}

/// Apple's on-device translation (`Translation`), with the languages the user installed
/// (Settings → General → Language & Region → Translation Languages).
///
/// It never downloads a language and never asks: a search should not stop for a download
/// dialog, and a language the user did not install is simply not translated. Nothing leaves
/// the device.
package struct SystemTextTranslator: TextTranslating {
    private let logger = Logger.processing

    package init() {}

    package func translate(_ text: String, from source: String, to target: String) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, source != target else { return nil }
        let sourceLanguage = Locale.Language(identifier: source)
        let targetLanguage = Locale.Language(identifier: target)
        guard await LanguageAvailability().status(from: sourceLanguage, to: targetLanguage) == .installed else { return nil }
        do {
            let session = TranslationSession(installedSource: sourceLanguage, target: targetLanguage)
            let translated = try await session.translate(trimmed).targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            return translated.isEmpty ? nil : translated
        } catch {
            logger.error("Translating a question from \(source, privacy: .public) to \(target, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
