//
//  IntegrationSettings.swift
//  NotifyAISettings
//

import Foundation
import NotifyAISupport
import Observation

/// Where notes go besides the app: an Obsidian folder. Off until the user sets it up.
@MainActor
@Observable
public final class IntegrationSettings {
    private enum Key {
        static let obsidianBookmark = "integrations.obsidian.bookmark"
        static let obsidianFolderName = "integrations.obsidian.folderName"
        static let obsidianAutomatic = "integrations.obsidian.automatic"
        static let redactsPersonalData = "integrations.redactsPersonalData"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// The bookmark of the chosen Obsidian folder.
    public package(set) var obsidianBookmark: Data? {
        didSet { defaults.set(obsidianBookmark, forKey: Key.obsidianBookmark) }
    }

    /// The folder's name, for showing which one is chosen.
    public package(set) var obsidianFolderName: String? {
        didSet { defaults.set(obsidianFolderName, forKey: Key.obsidianFolderName) }
    }

    /// Writes every finished note into the Obsidian folder.
    public var obsidianAutomatic: Bool {
        didSet { defaults.set(obsidianAutomatic, forKey: Key.obsidianAutomatic) }
    }

    /// Replaces e-mail addresses, phone numbers and IBANs in everything that is exported.
    public var redactsPersonalData: Bool {
        didSet { defaults.set(redactsPersonalData, forKey: Key.redactsPersonalData) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        obsidianBookmark = defaults.data(forKey: Key.obsidianBookmark)
        obsidianFolderName = defaults.string(forKey: Key.obsidianFolderName)
        obsidianAutomatic = defaults.bool(forKey: Key.obsidianAutomatic)
        redactsPersonalData = defaults.bool(forKey: Key.redactsPersonalData)
    }
}
