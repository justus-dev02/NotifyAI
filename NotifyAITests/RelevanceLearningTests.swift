//
//  RelevanceLearningTests.swift
//  NotifyAITests
//
//  The learning behind search and related notes: logistic regression, multiple-instance
//  learning, adapting to one user on the device, and the feedback the app collects.
//

import Foundation
@testable import NotifyAICore
@testable import NotifyAIKnowledge
@testable import NotifyAIPersistence
@testable import NotifyAISettings
@testable import NotifyAISupport
import Testing

/// Deterministic random numbers (SplitMix64).
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// Observations drawn from a known model.
private func examples(of model: LogisticModel, count: Int, seed: UInt64) -> [LabeledExample] {
    var random = SeededRandom(state: seed)
    return (0..<count).map { _ in
        let features = model.weights.map { _ in Double.random(in: 0...1, using: &random) }
        return LabeledExample(features: features, label: Double.random(in: 0..<1, using: &random) < model.probability(features))
    }
}

@Suite("Learning: logistic regression")
struct LogisticRegressionTests {
    @Test("Fitting recovers the weights the data was drawn from")
    func recoversWeights() {
        let truth = LogisticModel(bias: -1, weights: [3, -2])
        let fitted = LogisticRegression.fit(examples(of: truth, count: 20_000, seed: 1), prior: .uninformed(features: 2), precision: 0.01)
        #expect(abs(fitted.bias - truth.bias) < 0.15, "bias \(fitted.bias)")
        #expect(abs(fitted.weights[0] - 3) < 0.2, "weights \(fitted.weights)")
        #expect(abs(fitted.weights[1] + 2) < 0.2, "weights \(fitted.weights)")
    }

    @Test("Without observations the prior is the answer; a strong prior holds against few")
    func prior() {
        let prior = LogisticModel(bias: 0.5, weights: [1, 2])
        #expect(LogisticRegression.fit([], prior: prior, precision: 1) == prior)
        let contrary = examples(of: LogisticModel(bias: 0, weights: [-4, -4]), count: 20, seed: 2)
        let strong = LogisticRegression.fit(contrary, prior: prior, precision: 1_000)
        let weak = LogisticRegression.fit(contrary, prior: prior, precision: 0.1)
        #expect(abs(strong.weights[0] - 1) < 0.1)
        #expect(weak.weights[0] < strong.weights[0] - 1)
    }

    @Test("Multiple-instance learning finds the instance that decides a bag")
    func multipleInstance() {
        var random = SeededRandom(state: 3)
        // A bag is positive when one of its instances has a high first feature; the others
        // are noise, as most passages of a note that answers a question are.
        let bags = (0..<2_000).map { index -> LabeledBag in
            let positive = index.isMultiple(of: 2)
            var instances = (0..<4).map { _ in [Double.random(in: 0...0.4, using: &random), Double.random(in: 0...1, using: &random)] }
            if positive {
                instances[Int.random(in: 0..<4, using: &random)][0] = Double.random(in: 0.6...1, using: &random)
            }
            return LabeledBag(instances: instances, label: positive)
        }
        let model = LogisticRegression.fit(bags: bags, prior: .uninformed(features: 2), precision: 0.1)
        #expect(model.weights[0] > 5, "\(model.weights)")
        #expect(abs(model.weights[1]) < 1, "\(model.weights)")
        let correct = bags.count { bag in (model.best(of: bag.instances)?.probability ?? 0 >= 0.5) == bag.label }
        #expect(Double(correct) / Double(bags.count) > 0.95)
    }
}

@Suite("Learning: adapting on the device")
struct AdaptiveModelTests {
    private let shipped = LogisticModel(bias: -3.2, weights: [7, 3])

    @Test("Few observations change nothing")
    func needsData() {
        var model = AdaptiveLogisticModel(schema: "similarity,coverage", shipped: shipped)
        for example in examples(of: shipped, count: 6, seed: 4) {
            model.record(example)
        }
        #expect(model.refit() == .notEnoughData)
        #expect(model.current == shipped)
    }

    @Test("A user whose answers need less similarity moves the model")
    func followsConsistentFeedback() {
        // This user's notes answer from a similarity of about 0.25 on, the shipped model
        // only from about 0.4.
        let user = LogisticModel(bias: -2, weights: [8, 3])
        var model = AdaptiveLogisticModel(schema: "similarity,coverage", shipped: shipped)
        var outcomes: [AdaptiveLogisticModel.RefitOutcome] = []
        for example in examples(of: user, count: 1_000, seed: 5) where model.record(example) {
            outcomes.append(model.refit())
        }
        guard case .adopted = outcomes.last else {
            Issue.record("last refit: \(String(describing: outcomes.last))")
            return
        }
        let probe = [0.3, 0.1]
        let adapted = model.current.probability(probe)
        #expect(adapted > shipped.probability(probe) + 0.15)
        // The prior still holds it back, but it is now closer to the user than to what was shipped.
        #expect(abs(adapted - user.probability(probe)) < abs(adapted - shipped.probability(probe)), "\(adapted)")
    }

    @Test("Feedback that agrees with the shipped model keeps it close")
    func agreeingFeedback() {
        var model = AdaptiveLogisticModel(schema: "similarity,coverage", shipped: shipped)
        for example in examples(of: shipped, count: 300, seed: 6) where model.record(example) {
            model.refit()
        }
        for probe in [[0.2, 0.1], [0.5, 0.5], [0.8, 0.0]] {
            #expect(abs(model.current.probability(probe) - shipped.probability(probe)) < 0.1, "\(probe)")
        }
    }

    @Test("Observations are capped, a new shipped model keeps them, reset forgets them")
    func lifecycle() {
        var configuration = AdaptiveLogisticModel.Configuration()
        configuration.maximumExamples = 50
        var model = AdaptiveLogisticModel(schema: "similarity,coverage", shipped: shipped, configuration: configuration)
        for example in examples(of: LogisticModel(bias: -2, weights: [8, 3]), count: 80, seed: 7) {
            model.record(example)
        }
        #expect(model.examples.count == 50)
        let newShipped = LogisticModel(bias: -3, weights: [6, 3])
        model.rebase(on: newShipped)
        #expect(model.shipped == newShipped)
        #expect(model.examples.count == 50)
        model.reset()
        #expect(model.examples.isEmpty)
        #expect(model.current == newShipped)
    }
}

@Suite("Learning: feedback in the app")
@MainActor
struct RelevanceFeedbackTests {
    private static let observation = RelevanceObservation(family: "contextual", features: [0.3, 0.1])

    @Test("What is learned is saved, survives a restart and can be forgotten")
    func persistence() async throws {
        let url = try StorageLocations.temporary().relevanceLearningURL
        let learning = RelevanceLearning(fileURL: url)
        for index in 0..<12 {
            learning.learnSearch(Self.observation, answered: index.isMultiple(of: 2))
        }
        #expect(learning.observationCount == 12)
        await learning.waitForPendingWrites()

        let restarted = RelevanceLearning(fileURL: url)
        #expect(restarted.observationCount == 12)
        restarted.reset()
        #expect(restarted.observationCount == 0)
        #expect(restarted.models == RelevanceModels.shipped)
    }

    @Test("Switched off, nothing is learned and the shipped models decide")
    func disabled() {
        let enabled = Switch()
        let learning = RelevanceLearning(fileURL: nil) { enabled.isOn }
        learning.learnSearch(Self.observation, answered: true)
        #expect(learning.observationCount == 0)
        enabled.isOn = true
        learning.learnSearch(Self.observation, answered: true)
        #expect(learning.observationCount == 1)
    }

    @Test("An unknown model family or other features are ignored")
    func unknownFamily() {
        let learning = RelevanceLearning(fileURL: nil)
        learning.learnSearch(RelevanceObservation(family: "unknown", features: [1]), answered: true)
        learning.learnSearch(RelevanceObservation(family: "contextual", features: [1, 2, 3]), answered: true)
        #expect(learning.observationCount == 0)
    }

    @Test("Opening a found note teaches the search; each result is learned from once")
    func openedNote() async throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let notes = [
            ("Marketing-Runde", "Das Budget für die Kampagne liegt bei 12.000 Euro."),
            ("Budgetplanung", "Das Budget für das nächste Jahr steigt."),
        ]
        for (title, text) in notes {
            let note = Note(title: title, isTitleUserDefined: true, kind: .recording, status: .ready)
            let segments = Fixture.segments([text])
            note.setTranscript(encoded: try Transcript.encode(segments), plainText: Transcript.plainText(of: segments), engine: .appleSpeech)
            try store.insert(note)
        }
        let knowledge = KnowledgeIndexService(store: store, embedder: NoEmbedding(), persistence: nil)
        let chat = NoteChatModel(knowledge: knowledge, settings: makeIsolatedSettings(), availability: { _ in .unavailable(reason: "") })
        chat.send("Budget")
        await waitUntil { !chat.isResponding }
        let message = try #require(chat.messages.last)
        try #require(message.notes.count == 2)

        // The second note: it answered, the first one passed over did not.
        chat.noteOpened(message.notes[1].noteID, from: message.id)
        #expect(knowledge.learning.observationCount == 2)
        chat.noteOpened(message.notes[1].noteID, from: message.id)
        chat.rate(message.id, helpful: true)
        #expect(knowledge.learning.observationCount == 2)
        #expect(chat.messages.last?.rating == true)
    }
}

/// A setting a test switches while the code under test reads it from a `@Sendable` closure.
/// Tests run it on one thread, so no lock is needed.
private final class Switch: @unchecked Sendable {
    var isOn = false
}
