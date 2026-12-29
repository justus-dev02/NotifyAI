//
//  IntegrationError.swift
//  NotifyAIIntegrations
//

import Foundation

/// Why an export failed, in words the user can act on.
public enum IntegrationError: LocalizedError, Equatable {
    case notConfigured(String)
    case folderUnavailable

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let service):
            String(localized: "\(service) ist noch nicht eingerichtet. Du findest die Einstellung unter „Integrationen“.", bundle: .module)
        case .folderUnavailable:
            String(localized: "Auf den Obsidian-Ordner kann nicht mehr zugegriffen werden. Wähle ihn in den Einstellungen erneut aus.", bundle: .module)
        }
    }
}
