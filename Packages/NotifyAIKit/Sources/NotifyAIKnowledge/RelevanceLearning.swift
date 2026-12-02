//
//  RelevanceLearning.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAISettings
import NotifyAISupport
import Observation
import OSLog

/// Adapts the search and related notes to the user, on the device.
///
/// Every shown result carries the signals it was decided from (`RelevanceObservation`).
/// What the user does with it becomes an observation for the model of its family
/// (`AdaptiveLogisticModel`):
/// - **Search:** a note opened from an answer, as a source or as a matching note, answered
///   the question. Notes listed above it and passed over did not (the usual reading of
///   clicks: a user scans from the top). An answer rated helpful confirms its sources, one
///   rated unhelpful rejects them.
/// - **Related notes:** an opened related note belongs to the note; those listed above it and
///   passed over do not.
///
/// Each result is learned from once, from the first response to it. The learned models are
/// kept in `Learning/Relevance.json`: feature values and outcomes only, never a question or a
/// text. The user can switch learning off and forget everything learned (privacy settings).
@MainActor
@Observable
public final class RelevanceLearning {
    /// The models the search and related notes decide with now.
    package private(set) var models: RelevanceModels
    /// How many observations were learned from, for the settings.
    public private(set) var observationCount = 0

    @ObservationIgnored private let shipped: RelevanceModels
    @ObservationIgnored private var state: Stored
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let isEnabled: @MainActor () -> Bool
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger.processing

    /// What is written to disk.
    struct Stored: Codable, Equatable {
        var search: [String: AdaptiveLogisticModel] = [:]
        var related: [String: AdaptiveLogisticModel] = [:]
    }

    /// - Parameters:
    ///   - fileURL: Where the learned models are kept; `nil` keeps them in memory (tests).
    ///   - isEnabled: Whether to learn; when it returns `false`, nothing new is learned and
    ///     the shipped models decide.
    package init(
        shipped: RelevanceModels = .shipped,
        fileURL: URL?,
        isEnabled: @escaping @MainActor () -> Bool = { true }
    ) {
        self.shipped = shipped
        self.fileURL = fileURL
        self.isEnabled = isEnabled
        let stored = fileURL.flatMap { try? JSONDecoder().decode(Stored.self, from: Data(contentsOf: $0)) } ?? Stored()
        state = Self.align(stored, with: shipped)
        models = shipped
        updateModels()
    }

    /// Learning from the privacy setting "Aus meiner Nutzung lernen".
    package convenience init(fileURL: URL?, privacy: PrivacySettings) {
        self.init(fileURL: fileURL) { [weak privacy] in privacy?.learnsFromUsage ?? false }
    }

    /// Learns that a shown search result answered the question or did not.
    package func learnSearch(_ observation: RelevanceObservation, answered: Bool) {
        learn(observation, outcome: answered, in: \.search)
    }

    /// Learns that a shown related note belongs to the note or does not.
    package func learnRelated(_ observation: RelevanceObservation, related: Bool) {
        learn(observation, outcome: related, in: \.related)
    }

    /// Forgets everything learned from the user; the shipped models decide again.
    public func reset() {
        for key in state.search.keys { state.search[key]?.reset() }
        for key in state.related.keys { state.related[key]?.reset() }
        updateModels()
        save()
    }

    // MARK: - Learning

    private func learn(_ observation: RelevanceObservation, outcome: Bool, in kind: WritableKeyPath<Stored, [String: AdaptiveLogisticModel]>) {
        guard isEnabled(), var model = state[keyPath: kind][observation.family] else { return }
        if model.record(LabeledExample(features: observation.features, label: outcome)) {
            let outcome = model.refit()
            logger.info("Relevance model \(observation.family, privacy: .public) refitted: \(String(describing: outcome), privacy: .public)")
        }
        state[keyPath: kind][observation.family] = model
        updateModels()
        save()
    }

    /// The shipped decisions with the adapted models, unless learning is off.
    private func updateModels() {
        var models = shipped
        let enabled = isEnabled()
        for (family, adaptive) in state.search where enabled {
            models.search[family]?.model = adaptive.current
        }
        for (family, adaptive) in state.related where enabled {
            models.related[family]?.model = adaptive.current
        }
        self.models = models
        observationCount = (state.search.values.map(\.examples.count) + state.related.values.map(\.examples.count)).reduce(0, +)
    }

    /// Re-reads the setting, e.g. after learning was switched off or on.
    public func settingChanged() {
        updateModels()
    }

    /// One adaptive model per shipped decision. What was learned for a decision that still
    /// exists with the same features stays, refitted around the shipped model if it changed.
    static func align(_ stored: Stored, with shipped: RelevanceModels) -> Stored {
        func aligned(_ decisions: [String: RelevanceModels.Decision], _ stored: [String: AdaptiveLogisticModel]) -> [String: AdaptiveLogisticModel] {
            Dictionary(uniqueKeysWithValues: decisions.map { family, decision in
                guard var adaptive = stored[family], adaptive.schema == decision.schema else {
                    return (family, AdaptiveLogisticModel(schema: decision.schema, shipped: decision.model))
                }
                adaptive.rebase(on: decision.model)
                return (family, adaptive)
            })
        }
        return Stored(search: aligned(shipped.search, stored.search), related: aligned(shipped.related, stored.related))
    }

    // MARK: - Writing

    /// Writes the learned models after the writes before it, in order. The work itself runs in a
    /// `@concurrent` function, so the main actor only schedules it.
    private func save() {
        guard let fileURL else { return }
        let state = state
        let previous = pendingWrite
        let logger = logger
        pendingWrite = Task(priority: .utility) {
            await previous?.value
            await Self.write(state, to: fileURL, logger: logger)
        }
    }

    @concurrent
    private static func write(_ state: Stored, to fileURL: URL, logger: Logger) async {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            logger.error("Saving the learned relevance models failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Waits until everything learned is written (tests).
    func waitForPendingWrites() async {
        await pendingWrite?.value
    }
}
