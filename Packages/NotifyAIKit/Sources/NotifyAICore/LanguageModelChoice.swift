//
//  LanguageModelChoice.swift
//  NotifyAICore
//

import Foundation

/// The language model behind summaries and "Notizen fragen": Apple Intelligence, or a model
/// the user downloaded from Hugging Face (by its catalog identifier, `LocalLanguageModel.id`).
public enum LanguageModelChoice: Hashable, Sendable {
    case appleIntelligence
    case local(String)

    /// "apple" or "local.<id>", for the settings.
    package var storageValue: String {
        switch self {
        case .appleIntelligence: "apple"
        case .local(let id): "local.\(id)"
        }
    }

    package init?(storageValue: String) {
        if storageValue == "apple" {
            self = .appleIntelligence
            return
        }
        let parts = storageValue.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == "local", !parts[1].isEmpty else { return nil }
        self = .local(parts[1])
    }
}
