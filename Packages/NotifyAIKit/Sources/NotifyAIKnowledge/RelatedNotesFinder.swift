//
//  RelatedNotesFinder.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAICore
import NotifyAISupport

/// Why two notes are related.
public enum RelationReason: Hashable, Sendable {
    /// A label both notes carry ("Samsung").
    case label(String)
    case person(String)
    case place(String)
    case organization(String)
    case topic(String)
    case similarContent
    case sameWeek

    public var title: String {
        switch self {
        case .label(let name): name
        case .person(let name): name
        case .place(let name): name
        case .organization(let name): name
        case .topic(let topic): topic
        case .similarContent: String(localized: "Ähnlicher Inhalt", bundle: .module)
        case .sameWeek: String(localized: "Gleiche Woche", bundle: .module)
        }
    }

    public var symbolName: String {
        switch self {
        case .label: "tag.fill"
        case .person: "person"
        case .place: "mappin.and.ellipse"
        case .organization: "building.2"
        case .topic: "tag"
        case .similarContent: "text.magnifyingglass"
        case .sameWeek: "calendar"
        }
    }
}

public struct RelatedNote: Identifiable, Sendable {
    public let note: IndexedNote
    /// The probability that the notes belong together.
    let score: Double
    public let reasons: [RelationReason]
    /// What the decision was made from, for learning from whether the user opens the note.
    let observation: RelevanceObservation
    public var id: UUID { note.id }
}

/// Connects notes that belong together: the same topic, the same people, places or
/// organizations, similar content, close in time.
///
/// Each signal is measured, and a learned model (`RelevanceModels.related`) turns them into
/// the probability that the notes belong together; notes from its threshold on are shown, the
/// most probable first. How much each signal counts is learned, offline on synthetic projects
/// and on the device from the related notes the user opens (`RelevanceLearning`).
///
/// Shared keywords and labels are measured by how rare they are across all notes (inverse
/// document frequency): two notes sharing "Website-Relaunch" have more in common than two
/// notes sharing "Projekt". A label is the user's own statement that notes belong together.
struct RelatedNotesFinder: Sendable {
    /// Signals of one pair, in the order of `RelevanceModels.relatedFeatures`.
    struct Signals {
        /// Content: centered similarity, or for the fallback how far the similarity stands out.
        var content = 0.0
        /// Rarity of the rarest shared label, 0…1.
        var label = 0.0
        var persons = 0.0
        var placesAndOrganizations = 0.0
        /// Summed rarity of the shared keywords and topics.
        var topics = 0.0
        var sameWeek = 0.0

        var features: [Double] { [content, label, persons, placesAndOrganizations, topics, sameWeek] }
    }

    let index: KnowledgeIndex
    var relevance = RelevanceModels.shipped
    /// Content is only compared once there are a few notes to compare with: the mean that is
    /// removed, or the spread the fallback measures against, needs them.
    var minimumNotesForContent = 4
    /// Counts of shared people, places and keywords are capped: one more shared name in two
    /// long transcripts says little more.
    private let maximumCount = 3.0

    /// A candidate with its measured signals, before the model decides.
    struct Candidate {
        let note: IndexedNote
        let signals: Signals
        /// Shared labels, people, organizations, places and topics, in the order shown.
        let reasons: [RelationReason]
    }

    func related(to noteID: UUID, limit: Int = 5) -> [RelatedNote] {
        guard let source = index.notes[noteID] else { return [] }
        let family = relevance.relatedFamily(for: source.embeddingSpace)
        guard let decision = relevance.related[family] else { return [] }
        // Content is named when it carries at least half of what a pair needs beyond the
        // model's baseline to count as related.
        let neededForContent = (logit(decision.threshold) - decision.model.bias) / 2
        return candidates(for: source, family: family)
            .compactMap { candidate -> RelatedNote? in
                let features = candidate.signals.features
                let probability = decision.probability(features)
                guard probability >= decision.threshold else { return nil }
                var reasons = candidate.reasons
                if let weight = decision.model.weights.first, weight * candidate.signals.content >= neededForContent {
                    reasons.insert(.similarContent, at: reasons.firstIndex { if case .label = $0 { false } else { true } } ?? reasons.endIndex)
                }
                guard !reasons.isEmpty else { return nil }
                if candidate.signals.sameWeek > 0 { reasons.append(.sameWeek) }
                return RelatedNote(
                    note: candidate.note, score: probability, reasons: reasons,
                    observation: RelevanceObservation(family: family, features: features)
                )
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.note.createdAt > $1.note.createdAt }
            .prefix(limit)
            .map { $0 }
    }

    /// Every other note with its signals for `source`. Internal for training the model.
    func candidates(for source: IndexedNote, family: String) -> [Candidate] {
        let keywordIDF = keywordRarity()
        let labelIDF = labelRarity()
        let sourceLabels = Dictionary(source.labels.map { (NoteLabel.key($0), $0) }) { first, _ in first }
        let sourceKeywords = keywordKeys(of: source)
        let contentScores = family == RelevanceModels.fallback ? relativeContentScores(for: source) : centeredContentScores(for: source)

        return index.notes.values.filter { $0.id != source.id }.map { candidate in
            var reasons: [RelationReason] = []
            var signals = Signals()
            signals.content = contentScores[candidate.id] ?? 0

            // Labels the user gave both notes, the rarest one counts.
            let sharedLabels = candidate.labels.map(NoteLabel.key).filter { sourceLabels[$0] != nil }
            if let rarest = sharedLabels.max(by: { (labelIDF[$0] ?? 0) < (labelIDF[$1] ?? 0) }) {
                signals.label = labelIDF[rarest] ?? 0
                reasons += sharedLabels.prefix(2).compactMap { sourceLabels[$0] }.map(RelationReason.label)
            }

            let persons = shared(source.persons, candidate.persons)
            signals.persons = min(maximumCount, Double(persons.count))
            reasons += persons.prefix(2).map(RelationReason.person)

            let places = shared(source.entities.places, candidate.entities.places)
            let organizations = shared(source.entities.organizations, candidate.entities.organizations)
            signals.placesAndOrganizations = min(maximumCount, Double(places.count + organizations.count))
            reasons += organizations.prefix(1).map(RelationReason.organization)
            reasons += places.prefix(1).map(RelationReason.place)

            let candidateKeywords = keywordKeys(of: candidate)
            let sharedKeywords = sourceKeywords.keys.filter { candidateKeywords[$0] != nil }
            signals.topics = min(maximumCount, sharedKeywords.reduce(0.0) { $0 + (keywordIDF[$1] ?? 0) })
            let strongest = sharedKeywords.sorted { (keywordIDF[$0] ?? 0) > (keywordIDF[$1] ?? 0) }
            reasons += strongest.prefix(2).compactMap { sourceKeywords[$0] }.map(RelationReason.topic)

            if abs(source.createdAt.timeIntervalSince(candidate.createdAt)) <= 7 * 24 * 3_600 {
                signals.sameWeek = 1
            }
            return Candidate(note: candidate, signals: signals, reasons: reasons)
        }
    }

    private func logit(_ probability: Double) -> Double {
        let clamped = min(max(probability, 1e-9), 1 - 1e-9)
        return log(clamped / (1 - clamped))
    }

    // MARK: - Helpers

    /// Similarity of the note vectors after removing the mean of all notes in the same space:
    /// transcripts resemble each other more than anything else, so what two notes share beyond
    /// that decides.
    private func centeredContentScores(for source: IndexedNote) -> [UUID: Double] {
        guard let space = source.embeddingSpace else { return [:] }
        let peers = index.notes.values.filter { $0.embeddingSpace == space && $0.vector != nil }
        guard peers.count >= minimumNotesForContent, let mean = EmbeddingVector.mean(of: peers.compactMap(\.vector)),
              let sourceVector = source.vector.flatMap({ centered($0, mean) })
        else { return [:] }
        var scores: [UUID: Double] = [:]
        for candidate in peers where candidate.id != source.id {
            guard let vector = candidate.vector.flatMap({ centered($0, mean) }) else { continue }
            scores[candidate.id] = Double(sourceVector.similarity(to: vector))
        }
        return scores
    }

    private func centered(_ vector: EmbeddingVector, _ mean: EmbeddingVector) -> EmbeddingVector? {
        EmbeddingVector.normalized(zip(vector.values, mean.values).map { $0 - $1 }).map(EmbeddingVector.init)
    }

    /// How far each candidate's similarity lies above the average, in standard deviations.
    ///
    /// Apple's sentence embeddings share a common direction: averaged note vectors of a
    /// marketing meeting and a statistics lecture measured 0.60. Absolute similarities mean
    /// little; what matters is how much more similar a note is than the others.
    private func relativeContentScores(for source: IndexedNote) -> [UUID: Double] {
        guard let sourceVector = source.vector else { return [:] }
        let similarities: [(UUID, Double)] = index.notes.values.compactMap { candidate in
            guard candidate.id != source.id, candidate.languageCode == source.languageCode, let vector = candidate.vector else { return nil }
            return (candidate.id, Double(sourceVector.similarity(to: vector)))
        }
        guard similarities.count >= minimumNotesForContent else { return [:] }
        let values = similarities.map(\.1)
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        let deviation = variance.squareRoot()
        guard deviation > 1e-6 else { return [:] }
        return Dictionary(uniqueKeysWithValues: similarities.map { id, similarity in
            (id, (similarity - mean) / deviation)
        })
    }

    /// Names present in both lists, matched loosely ("Anna" ↔ "Anna Schmidt").
    private func shared(_ lhs: [String], _ rhs: [String]) -> [String] {
        lhs.filter { name in
            !TextAnalysis.isSpeakerLabel(name) && rhs.contains { HybridRetriever.name($0, matches: name) }
        }
    }

    /// Normalized keyword → display form.
    private func keywordKeys(of note: IndexedNote) -> [String: String] {
        var keys: [String: String] = [:]
        for keyword in note.keywords + note.topics {
            let key = TextAnalysis.terms(in: keyword, languageCode: note.languageCode).joined(separator: " ")
            if !key.isEmpty, keys[key] == nil {
                keys[key] = keyword
            }
        }
        return keys
    }

    /// Inverse document frequency of every label, scaled like `keywordRarity`.
    private func labelRarity() -> [String: Double] {
        rarity(of: index.notes.values.map { Set($0.labels.map(NoteLabel.key)) })
    }

    /// Inverse document frequency of every keyword, scaled so a keyword that appears in only
    /// two notes scores about 1 and one that appears everywhere about 0.
    private func keywordRarity() -> [String: Double] {
        rarity(of: index.notes.values.map { Set(keywordKeys(of: $0).keys) })
    }

    /// Scaled inverse document frequency of every key: 1 for a key two notes share, 0 for one
    /// every note has.
    private func rarity(of keysPerNote: [Set<String>]) -> [String: Double] {
        var documentFrequency: [String: Int] = [:]
        for keys in keysPerNote {
            for key in keys {
                documentFrequency[key, default: 0] += 1
            }
        }
        let count = Double(max(index.notes.count, 2))
        let maximum = log(count / 2) + 1
        return documentFrequency.mapValues { df in
            max(0, (log(count / Double(df)) + 1) / maximum)
        }
    }
}
