//
//  AppLink.swift
//  NotifyAI
//

import Foundation

/// The app's pages on the web (`website/`). The legal pages are part of the app: `LegalDocument`.
enum AppLink: String, CaseIterable, Identifiable {
    case support

    var id: String { rawValue }

    private static let website = "https://electricitybird.eu/notifyai/"

    var url: URL? {
        switch self {
        case .support: URL(string: Self.website + (LegalDocument.language == "de" ? "#support" : "en/#support"))
        }
    }

    var title: String {
        switch self {
        case .support: String(localized: "Hilfe und Support")
        }
    }
}
