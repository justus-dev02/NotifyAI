//
//  AdaptiveLogisticModel.swift
//  NotifyAISupport
//

import Foundation

/// A model learned offline that adapts to what one user does, on the device.
///
/// The shipped model is the prior (`LogisticRegression.fit(_:prior:precision:)`): with few
/// observations the model stays close to it, with many consistent ones it follows them. A
/// refit is adopted only if it predicts the newest observations, which it was not fitted on,
/// at least as well as the shipped model; otherwise the shipped model answers again. Noisy
/// or contradictory feedback can therefore never make the model worse than it was shipped.
///
/// Only feature values and outcomes are kept, never texts: what a user searched for cannot
/// be read from them.
package struct AdaptiveLogisticModel: Codable, Equatable, Sendable {
    /// How learning proceeds. The values were chosen by simulating users (docs/Quality.md,
    /// "Learning on the device").
    package struct Configuration: Codable, Equatable, Sendable {
        /// Strength of the prior, in the unit of one observation at probability ½ with
        /// features of size 1: 40 means the shipped model weighs like about 160 observations.
        package var precision = 40.0
        /// Below this many observations of each outcome the shipped model answers.
        package var minimumPerOutcome = 8
        /// A refit is due after this many new observations.
        package var refitInterval = 10
        /// The oldest observations are dropped beyond this many.
        package var maximumExamples = 1_000
        /// The newest share of observations a refit is checked on.
        package var holdoutShare = 0.25

        package init() {}
    }

    /// Describes the features; observations of another schema are discarded.
    package let schema: String
    package private(set) var shipped: LogisticModel
    package private(set) var current: LogisticModel
    /// Oldest first.
    package private(set) var examples: [LabeledExample] = []
    package private(set) var observationsSinceRefit = 0
    package var configuration: Configuration

    package init(schema: String, shipped: LogisticModel, configuration: Configuration = Configuration()) {
        self.schema = schema
        self.shipped = shipped
        current = shipped
        self.configuration = configuration
    }

    package var isAdapted: Bool { current != shipped }

    /// Adds an observation; returns whether a refit is due.
    @discardableResult
    package mutating func record(_ example: LabeledExample) -> Bool {
        guard example.features.count == shipped.weights.count else { return false }
        examples.append(example)
        if examples.count > configuration.maximumExamples {
            examples.removeFirst(examples.count - configuration.maximumExamples)
        }
        observationsSinceRefit += 1
        return observationsSinceRefit >= configuration.refitInterval
    }

    package enum RefitOutcome: Equatable, Sendable {
        /// Too few observations of one outcome; the shipped model answers.
        case notEnoughData
        /// The refit predicted the newest observations worse than the shipped model.
        case rejected(heldOutLoss: Double, shippedLoss: Double)
        case adopted(heldOutLoss: Double, shippedLoss: Double)
    }

    @discardableResult
    package mutating func refit() -> RefitOutcome {
        observationsSinceRefit = 0
        let positives = examples.count { $0.label }
        guard positives >= configuration.minimumPerOutcome, examples.count - positives >= configuration.minimumPerOutcome else {
            current = shipped
            return .notEnoughData
        }
        let holdoutCount = max(1, Int((Double(examples.count) * configuration.holdoutShare).rounded()))
        let training = Array(examples.dropLast(holdoutCount))
        let holdout = Array(examples.suffix(holdoutCount))
        let candidate = LogisticRegression.fit(training, prior: shipped, precision: configuration.precision)
        let heldOutLoss = LogisticRegression.logLoss(of: candidate, on: holdout)
        let shippedLoss = LogisticRegression.logLoss(of: shipped, on: holdout)
        guard heldOutLoss <= shippedLoss else {
            current = shipped
            return .rejected(heldOutLoss: heldOutLoss, shippedLoss: shippedLoss)
        }
        current = LogisticRegression.fit(examples, prior: shipped, precision: configuration.precision)
        return .adopted(heldOutLoss: heldOutLoss, shippedLoss: shippedLoss)
    }

    /// A new app version ships another model: the observations stay and are fitted again
    /// around it.
    package mutating func rebase(on newShipped: LogisticModel) {
        guard newShipped != shipped else { return }
        shipped = newShipped
        current = newShipped
        if newShipped.weights.count != examples.first?.features.count {
            examples.removeAll()
        }
        refit()
    }

    /// Forgets everything learned from the user.
    package mutating func reset() {
        examples.removeAll()
        observationsSinceRefit = 0
        current = shipped
    }
}
