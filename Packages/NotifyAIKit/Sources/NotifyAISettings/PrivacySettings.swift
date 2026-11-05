//
//  PrivacySettings.swift
//  NotifyAISettings
//

import Foundation
import NotifyAISupport
import Observation

/// App lock, backups and learning from usage.
@MainActor
@Observable
public final class PrivacySettings {
    private enum Key {
        static let appLock = "privacy.appLock"
        static let includeInBackup = "privacy.includeInBackup"
        static let learnsFromUsage = "privacy.learnsFromUsage"
    }

    @ObservationIgnored private let defaults: UserDefaults

    public var appLockEnabled: Bool {
        didSet { defaults.set(appLockEnabled, forKey: Key.appLock) }
    }

    /// Whether recordings and notes are part of iCloud / computer backups. Off by default:
    /// data stays in the app until the user decides otherwise.
    public var includeInBackup: Bool {
        didSet { defaults.set(includeInBackup, forKey: Key.includeInBackup) }
    }

    /// Whether search and related notes adapt to what the user opens and rates. On by
    /// default: only numbers are kept, on the device (`RelevanceLearning`).
    public var learnsFromUsage: Bool {
        didSet { defaults.set(learnsFromUsage, forKey: Key.learnsFromUsage) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        appLockEnabled = defaults.bool(forKey: Key.appLock)
        includeInBackup = defaults.bool(forKey: Key.includeInBackup)
        learnsFromUsage = defaults.object(forKey: Key.learnsFromUsage) as? Bool ?? true
    }
}
