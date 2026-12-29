//
//  AppLink.swift
//  NotifyAI
//

import Foundation

/// The app's pages on the web (`website/`). The App Store requires the privacy policy to be
/// reachable from inside the app (App Review Guideline 5.1.1).
enum AppLink: String, CaseIterable, Identifiable {
    case privacyPolicy
    case support
    case imprint

    var id: String { rawValue }

    private static let website = "https://justus-dev02.github.io/NotifyAI/"

    var url: URL? {
        switch self {
        case .privacyPolicy: URL(string: Self.website + "datenschutz.html")
        case .support: URL(string: Self.website + "#support")
        case .imprint: URL(string: Self.website + "impressum.html")
        }
    }

    var title: String {
        switch self {
        case .privacyPolicy: String(localized: "Datenschutzerklärung")
        case .support: String(localized: "Hilfe und Support")
        case .imprint: String(localized: "Impressum")
        }
    }
}
