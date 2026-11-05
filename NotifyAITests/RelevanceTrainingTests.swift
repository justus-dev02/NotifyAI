//
//  RelevanceTrainingTests.swift
//  NotifyAITests
//
//  Trains RelevanceModels.json. Runs only when asked to (scripts/train-relevance.sh sets
//  NOTIFYAI_TRAIN_RELEVANCE); the models and a report are attached to the test result, from
//  where the script copies them into the package and docs/.
//
//  1. Fit: synthetic training projects (SyntheticTrainingCorpus.json, split "train").
//  2. Choose regularization and threshold: synthetic validation projects.
//  3. Measure: the hand-labeled SearchEvaluationCorpus.json, which nothing is learned from.
//  4. Simulate users who give feedback, to choose how strongly the shipped model holds
//     against what the device learns (AdaptiveLogisticModel.Configuration.precision).
//
//  NOTIFYAI_SEARCH_MODELS lists folders of Core ML embedding models (ml/install_model.sh),
//  separated by ":", for which models are learned and measured as well.
//

import Foundation
@testable import NotifyAIKnowledge
@testable import NotifyAISupport
import Testing

private let environment = ProcessInfo.processInfo.environment

@Suite("Relevance training", .enabled(if: environment["NOTIFYAI_TRAIN_RELEVANCE"] != nil), .serialized)
struct RelevanceTrainingTests {
    /// The embeddings to learn for: name of the family and the embedder.
    private static func embedders() -> [(family: String, embedder: any SentenceEmbedding)] {
        var result: [(String, any SentenceEmbedding)] = []
        let contextual = ContextualSentenceEmbedder()
        if contextual.modelStatus(for: "de") == .installed, let space = contextual.space(for: "de"), let family = RelevanceModels.family(of: space) {
            result.append((family, CachingEmbedder(contextual)))
        }
        for path in (environment["NOTIFYAI_SEARCH_MODELS"] ?? "").split(separator: ":") {
            guard let model = try? CoreMLSentenceEmbedder(directory: URL(filePath: String(path), directoryHint: .isDirectory), fallback: contextual),
                  let space = model.space(for: "de")
            else {
                Issue.record("No Core ML model in \(path)")
                continue
            }
            result.append((space, CachingEmbedder(model)))
        }
        return result
    }

    @Test("Learn the search and related-notes models")
    func train() throws {
        let corpus = SyntheticCorpus.shared
        var models = RelevanceModels(search: [:], related: [:])
        var report = ["# Relevance training", "", "Synthetic corpus: \(corpus.notes.count) notes, \(corpus.queries.count) questions.", ""]

        // Full text: no vectors.
        let fullText = learnSearch(corpus, family: RelevanceModels.fullText, embedder: NoEmbedding(), report: &report)
        models.search[RelevanceModels.fullText] = fullText
        models.related[RelevanceModels.fallback] = learnRelated(corpus, family: RelevanceModels.fallback, embedder: SentenceEmbedder(), report: &report)

        for (family, embedder) in Self.embedders() {
            models.search[family] = learnSearch(corpus, family: family, embedder: embedder, report: &report)
            models.related[family] = learnRelated(corpus, family: family, embedder: embedder, report: &report)
        }

        report += ["", "## Measured on SearchEvaluationCorpus.json", ""]
        report += evaluate(models, embedder: NoEmbedding(), name: "full text only")
        for (family, embedder) in Self.embedders() {
            report += evaluate(models, embedder: embedder, name: family)
        }

        if let (family, embedder) = Self.embedders().first, let decision = models.search[family] {
            report += ["", "## Learning on the device (simulated users, \(family))", ""]
            report += simulateUsers(corpus, family: family, embedder: embedder, decision: decision)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        Attachment.record(try encoder.encode(models), named: "RelevanceModels.json")
        Attachment.record(Data(report.joined(separator: "\n").utf8), named: "RelevanceTraining.md")
    }

    // MARK: - Steps

    private func learnSearch(
        _ corpus: SyntheticCorpus, family: String, embedder: any SentenceEmbedding, report: inout [String]
    ) -> RelevanceModels.Decision {
        let features = family == RelevanceModels.fullText ? RelevanceModels.fullTextFeatures : RelevanceModels.searchFeatures
        let train = corpus.index("train", embedder: embedder)
        let validation = corpus.index("validation", embedder: embedder)
        let trainingSamples = RelevanceTraining.searchSamples(
            corpus.queries(in: "train"), index: train.index, ids: train.ids, embedder: embedder, family: family
        )
        let validationSamples = RelevanceTraining.searchSamples(
            corpus.queries(in: "validation"), index: validation.index, ids: validation.ids, embedder: embedder, family: family
        )
        let (model, precision) = RelevanceTraining.fitSearch(training: trainingSamples, validation: validationSamples, features: features.count)
        let threshold = RelevanceTraining.searchThreshold(validationSamples, model: model)
        let f1Score = RelevanceTraining.outcome(validationSamples, model: model, threshold: threshold).f1Score
        let line = "search \(family): weights \(model.weights.map { $0.formatted(.number.precision(.fractionLength(3))) }), "
            + "bias \(model.bias.formatted(.number.precision(.fractionLength(3)))), precision \(precision), threshold \(threshold.formatted()), "
            + "validation F1 \(f1Score.formatted(.number.precision(.fractionLength(3)))) (\(trainingSamples.count) training, \(validationSamples.count) validation questions)"
        report.append("- " + line)
        return RelevanceModels.Decision(
            features: features, model: model, threshold: threshold,
            provenance: "Learned on SyntheticTrainingCorpus.json (train), threshold by F1 on its validation projects: " + line
        )
    }

    private func learnRelated(
        _ corpus: SyntheticCorpus, family: String, embedder: any SentenceEmbedding, report: inout [String]
    ) -> RelevanceModels.Decision {
        let train = corpus.index("train", embedder: embedder)
        let validation = corpus.index("validation", embedder: embedder)
        let trainingPairs = RelevanceTraining.relatedExamples(index: train.index, projects: train.projects, family: family)
        let validationPairs = RelevanceTraining.relatedExamples(index: validation.index, projects: validation.projects, family: family)
        let (model, precision) = RelevanceTraining.fitRelated(training: trainingPairs.map(\.example), validation: validationPairs.map(\.example))
        let threshold = RelevanceTraining.bestThreshold { RelevanceTraining.relatedF1(validationPairs, model: model, threshold: $0) }
        let f1Score = RelevanceTraining.relatedF1(validationPairs, model: model, threshold: threshold)
        let line = "related \(family): weights \(zip(RelevanceModels.relatedFeatures, model.weights).map { "\($0) \($1.formatted(.number.precision(.fractionLength(2))))" }), "
            + "bias \(model.bias.formatted(.number.precision(.fractionLength(2)))), precision \(precision), threshold \(threshold.formatted()), "
            + "validation F1 \(f1Score.formatted(.number.precision(.fractionLength(3)))) (\(trainingPairs.count) training pairs)"
        report.append("- " + line)
        return RelevanceModels.Decision(
            features: RelevanceModels.relatedFeatures, model: model, threshold: threshold,
            provenance: "Learned on SyntheticTrainingCorpus.json (train), threshold by F1 on its validation projects: " + line
        )
    }

    /// Search and related notes on the hand-labeled corpus.
    private func evaluate(_ models: RelevanceModels, embedder: any SentenceEmbedding, name: String) -> [String] {
        let corpus = SearchCorpus.shared
        let (index, ids) = corpus.index(embedder: embedder)
        let retriever = HybridRetriever(index: index, embedder: embedder, relevance: models)
        func metrics(_ kind: SearchCorpus.Kind) -> String {
            let value = SearchCorpus.evaluate(corpus.queries(kind), retriever: retriever, ids: ids)
            return "\(kind.rawValue) R@1 \(value.recallAt1.formatted(.number.precision(.fractionLength(2)))) "
                + "R@3 \(value.recallAt3.formatted(.number.precision(.fractionLength(2)))) MRR \(value.mrr.formatted(.number.precision(.fractionLength(2))))"
        }
        let falseHits = SearchCorpus.falseHitRate(corpus.queries(.negative), retriever: retriever)
        let related = RelatedNotesQualityTests.evaluate(index, ids: ids, corpus: corpus, finder: RelatedNotesFinder(index: index, relevance: models))
        return [
            "- **\(name)**: \(metrics(.lexical)); \(metrics(.paraphrase)); \(metrics(.crosslingual)); false hits \(falseHits.formatted(.number.precision(.fractionLength(3)))); "
                + "related R@3 \(related.recallAt3.formatted(.number.precision(.fractionLength(2)))) precision \(related.precision.formatted(.number.precision(.fractionLength(2)))) (\(related.listed) listed)",
        ]
    }

    /// Users of the validation projects who ask one kind of question each and open the note
    /// that answers; F1 on their later questions before and after learning, per precision.
    private func simulateUsers(_ corpus: SyntheticCorpus, family: String, embedder: any SentenceEmbedding, decision: RelevanceModels.Decision) -> [String] {
        let validation = corpus.index("validation", embedder: embedder)
        let queries = corpus.queries(in: "validation")
        let users: [(String, [SyntheticCorpus.Query])] = [
            ("asks in other words", queries.filter { $0.kind == "paraphrase" || $0.kind == "crosslingual" }),
            ("asks with the note's words", queries.filter { $0.kind == "lexical" }),
            ("asks everything", queries),
        ]
        var lines = ["| precision | " + users.map(\.0).joined(separator: " | ") + " |", "|---|" + String(repeating: "---|", count: users.count)]
        let samples = users.map { _, queries in
            RelevanceTraining.searchSamples(queries, index: validation.index, ids: validation.ids, embedder: embedder, family: family)
        }
        let before = samples.map { userSamples in
            let (_, evaluation) = RelevanceTraining.split(userSamples)
            return RelevanceTraining.outcome(evaluation, model: decision.model, threshold: decision.threshold).f1Score
        }
        lines.append("| shipped only | " + before.map { $0.formatted(.number.precision(.fractionLength(3))) }.joined(separator: " | ") + " |")
        for precision in [2.5, 5, 10, 20, 40, 80, 160] {
            let after = samples.map { RelevanceTraining.simulate($0, decision: decision, precision: precision) }
            lines.append("| \(precision.formatted()) | " + after.map { $0.formatted(.number.precision(.fractionLength(3))) }.joined(separator: " | ") + " |")
        }
        return lines
    }
}
