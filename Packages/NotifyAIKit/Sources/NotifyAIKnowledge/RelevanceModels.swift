//
//  RelevanceModels.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAISupport
import OSLog

/// The learned models that decide what the search finds and which notes are related.
///
/// Nothing in these decisions is set by hand. Each model is a logistic regression that
/// turns measured signals (features) into the probability that a note answers a question, or
/// that two notes belong together:
/// - **Offline**, on synthetic notes and questions generated on the device
///   (`NotifyAITests/SyntheticTrainingCorpus.json`, ml/README.md): fitted on the training
///   projects, the decision threshold chosen on the validation projects, measured on the
///   hand-labeled `SearchEvaluationCorpus.json`, which nothing is learned from
///   (docs/Quality.md). The result ships in `RelevanceModels.json`.
/// - **On the device**, from what the user does (`RelevanceLearning`): opened sources and
///   notes, answers rated helpful or not, related notes opened.
///
/// The threshold is a probability. What similarity and coverage reach it is what the models
/// learn: when the device learns that this user's questions need less overlap to be answered,
/// less overlap is enough.
///
/// Similarities of different embedding models are not comparable, so there is one model per
/// family of vector spaces; a family without a model is searched by full text only, as are
/// passages without vectors.
package struct RelevanceModels: Codable, Equatable, Sendable {
    /// A model with the names of its features and its decision threshold.
    package struct Decision: Codable, Equatable, Sendable {
        package var features: [String]
        package var model: LogisticModel
        /// From this probability on, a note answers or is related.
        package var threshold: Double
        /// How the model was made, for docs/Quality.md and diagnostics.
        package var provenance: String

        package var schema: String { features.joined(separator: ",") }

        package func probability(_ values: [Double]) -> Double {
            model.probability(values)
        }
    }

    /// Search: by vector family; `fullText` for passages without comparable vectors.
    package var search: [String: Decision]
    /// Related notes: by vector family; `fallback` for notes without vectors a model was
    /// learned for, whose content counts by how far their similarity stands out.
    package var related: [String: Decision]

    package static let fullText = "fulltext"
    package static let fallback = "fallback"

    // MARK: Features

    /// Search, passages with a meaning vector: the best window's similarity to the question
    /// and the coverage of the question's terms (`HybridRetriever`).
    package static let searchFeatures = ["similarity", "coverage"]
    /// Search, passages without one.
    package static let fullTextFeatures = ["coverage"]
    /// Related notes (`RelatedNotesFinder`).
    package static let relatedFeatures = ["content", "label", "persons", "placesAndOrganizations", "topics", "sameWeek"]

    /// The family of a vector space: models of the same family produce comparable
    /// similarities, also across revisions the system installs. `nil` for spaces no model
    /// was learned for.
    package static func family(of space: String?) -> String? {
        guard let space else { return nil }
        if ContextualSentenceEmbedder.isCalibrated(space: space) { return "contextual" }
        if let model = CoreMLSentenceEmbedder.family(of: space) { return model }
        return nil
    }

    package func searchDecision(for space: String?) -> Decision? {
        Self.family(of: space).flatMap { search[$0] }
    }

    package var fullTextDecision: Decision? {
        search[Self.fullText]
    }

    package func decision(for observation: RelevanceObservation) -> Decision? {
        search[observation.family]
    }

    /// The family related notes of a space are decided with.
    package func relatedFamily(for space: String?) -> String {
        Self.family(of: space).flatMap { related[$0] == nil ? nil : $0 } ?? Self.fallback
    }

    // MARK: Shipped models

    /// The models learned offline, from `RelevanceModels.json`.
    package static let shipped: Self = {
        guard let url = Bundle.module.url(forResource: "RelevanceModels", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let models = try? JSONDecoder().decode(Self.self, from: data)
        else {
            Logger.processing.fault("RelevanceModels.json is missing or invalid; search finds nothing")
            return Self(search: [:], related: [:])
        }
        return models
    }()
}

/// The signals a decision was made from, kept with a shown result so that the user's
/// response to it can be learned (`RelevanceLearning`). Numbers only, no text.
package struct RelevanceObservation: Codable, Hashable, Sendable {
    /// The model family (`RelevanceModels.search` or `related`).
    package let family: String
    package let features: [Double]
}
