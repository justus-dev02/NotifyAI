//
//  LanguageModelAvailability.swift
//  NotifyAILanguageModels
//

import Foundation
import FoundationModels
import NotifyAICore

/// Whether the chosen language model can be used right now, and if not, why.
public enum LanguageModelAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)

    /// Apple's on-device model (Apple Intelligence).
    public static func current(for language: TranscriptionLanguage) -> Self {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            guard model.supportsLocale(language.locale) else {
                return .unavailable(reason: String(localized: "Apple Intelligence unterstützt \(language.displayName) noch nicht.", bundle: .module))
            }
            return .available
        case .unavailable(.deviceNotEligible):
            return .unavailable(reason: String(localized: "Dieses Gerät unterstützt Apple Intelligence nicht.", bundle: .module))
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable(reason: String(localized: "Apple Intelligence ist in den Systemeinstellungen deaktiviert.", bundle: .module))
        case .unavailable(.modelNotReady):
            return .unavailable(reason: String(localized: "Das Sprachmodell von Apple Intelligence wird noch geladen. Bitte versuche es später erneut.", bundle: .module))
        case .unavailable:
            return .unavailable(reason: String(localized: "Apple Intelligence ist derzeit nicht verfügbar.", bundle: .module))
        }
    }

    /// A downloaded model: it runs with MLX on the GPU, which needs iOS / macOS 27, a real
    /// device (the simulator has no MLX support), enough memory and the downloaded files.
    static func local(_ model: LocalLanguageModel, isInstalled: Bool) -> Self {
        guard LocalLanguageModel.isSupportedOnThisSystem else {
            return .unavailable(reason: LocalLanguageModel.unsupportedSystemReason)
        }
        guard model.fitsThisDevice else {
            return .unavailable(reason: String(localized: "\(model.name) braucht mehr Arbeitsspeicher, als dieses Gerät hat.", bundle: .module))
        }
        guard isInstalled else {
            return .unavailable(reason: String(localized: "\(model.name) ist nicht geladen. Lade das Modell in den Einstellungen unter „Zusammenfassung“ › „Sprachmodell“.", bundle: .module))
        }
        return .available
    }
}
