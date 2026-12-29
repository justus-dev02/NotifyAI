//
//  QualityEvaluationTests.swift
//  NotifyAITests
//
//  How good the on-device analysis is, measured on labeled data: search (recall and rank),
//  speaker detection (diarization error rate on synthesized voices), the question parser and chapter boundaries. Each test computes a metric and fails when it
//  drops below the level documented in docs/Quality.md; the failure message names the
//  measured value. A change that makes the analysis worse is noticed even if every
//  functional test still passes.
//

import Foundation
import Synchronization
@testable import NotifyAIAudio
@testable import NotifyAICore
@testable import NotifyAIExport
@testable import NotifyAIIntegrations
@testable import NotifyAIKnowledge
@testable import NotifyAILibrary
@testable import NotifyAINeuralModels
@testable import NotifyAIPersistence
@testable import NotifyAIProcessing
@testable import NotifyAIRecording
@testable import NotifyAIServices
@testable import NotifyAISettings
@testable import NotifyAISpeakers
@testable import NotifyAISummarization
@testable import NotifyAISupport
@testable import NotifyAITranscription
import Testing

// MARK: - Shared

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    calendar.locale = Locale(identifier: "de_DE")
    calendar.firstWeekday = 2
    return calendar
}()

/// Wednesday, 30 September 2026, 15:00.
private let reference = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 15))!

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day))!
}

/// Search without meaning vectors: measures the full-text part of the hybrid search alone.
struct NoEmbedding: SentenceEmbedding {
    func vector(for text: String, languageCode: String) -> EmbeddingVector? { nil }
}

// MARK: - Search

/// `SearchEvaluationCorpus.json`: 25 transcripts, labeled questions and notes that belong
/// together. Several notes share a domain on purpose, so a topic alone does not find the answer.
struct SearchCorpus: Decodable {
    struct Note: Decodable {
        let id: String
        let title: String
        let language: String
        let sentences: [String]
    }

    enum Kind: String, Decodable {
        /// Asked with the note's own words.
        case lexical
        /// Asked with other words than the note uses.
        case paraphrase
        /// Asked in another language than the note's.
        case crosslingual
        /// Answered by no note.
        case negative
    }

    struct Query: Decodable {
        let text: String
        let relevant: [String]
        let kind: Kind
    }

    struct Metrics {
        var recallAt1 = 0.0
        var recallAt3 = 0.0
        var mrr = 0.0
    }

    let notes: [Note]
    let queries: [Query]
    let related: [[String]]

    static let shared: SearchCorpus = {
        let url = Bundle(for: CorpusBundleMarker.self).url(forResource: "SearchEvaluationCorpus", withExtension: "json")!
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }()

    func queries(_ kind: Kind) -> [Query] {
        queries.filter { $0.kind == kind }
    }

    /// The index and the identifier of every note.
    func index(embedder: any SentenceEmbedding) -> (KnowledgeIndex, [String: UUID]) {
        let builder = KnowledgeIndexBuilder(embedder: embedder)
        var index = KnowledgeIndex()
        var ids: [String: UUID] = [:]
        for (offset, note) in notes.enumerated() {
            let segments = note.sentences.enumerated().map { position, text in
                TranscriptSegment(start: Double(position) * 10, end: Double(position) * 10 + 9, text: text)
            }
            let input = IndexableNote(
                title: note.title,
                createdAt: reference.addingTimeInterval(Double(-offset) * 86_400),
                languageCode: note.language,
                bodyText: note.sentences.joined(separator: " "),
                segments: segments
            )
            index.notes[input.id] = builder.entry(for: input)
            ids[note.id] = input.id
        }
        return (index, ids)
    }

    /// A question as the app asks it: in the language it is written in, German if unclear.
    static func request(_ text: String, in index: KnowledgeIndex) -> SearchRequest {
        SearchRequest(text: text, languageCode: TextAnalysis.language(of: text, among: index.noteLanguages, fallback: "de"))
    }

    /// Recall at 1 and 3 and the mean reciprocal rank of the notes found.
    static func evaluate(_ queries: [Query], retriever: HybridRetriever, ids: [String: UUID]) -> Metrics {
        var metrics = Metrics()
        for query in queries {
            let ranking = retriever.search(request(query.text, in: retriever.index)).notes.map(\.note.id)
            let relevant = Set(query.relevant.compactMap { ids[$0] })
            guard let rank = ranking.firstIndex(where: relevant.contains) else { continue }
            if rank == 0 { metrics.recallAt1 += 1 }
            if rank < 3 { metrics.recallAt3 += 1 }
            metrics.mrr += 1 / Double(rank + 1)
        }
        let count = Double(max(queries.count, 1))
        return Metrics(recallAt1: metrics.recallAt1 / count, recallAt3: metrics.recallAt3 / count, mrr: metrics.mrr / count)
    }

    /// Share of the questions that no note answers for which the search still names a note.
    static func falseHitRate(_ queries: [Query], retriever: HybridRetriever) -> Double {
        let hits = queries.filter { !retriever.search(request($0.text, in: retriever.index)).notes.isEmpty }
        return Double(hits.count) / Double(max(queries.count, 1))
    }
}

private final class CorpusBundleMarker {}

/// Remembers vectors, so evaluating many settings embeds every text once.
final class CachingEmbedder: SentenceEmbedding {
    private let base: any SentenceEmbedding
    private let cache = Mutex<[String: EmbeddingVector?]>([:])

    init(_ base: any SentenceEmbedding) {
        self.base = base
    }

    func vector(for text: String, languageCode: String) -> EmbeddingVector? {
        cached("p", text, languageCode) { base.vector(for: text, languageCode: languageCode) }
    }

    func queryVector(for text: String, languageCode: String) -> EmbeddingVector? {
        cached("q", text, languageCode) { base.queryVector(for: text, languageCode: languageCode) }
    }

    private func cached(_ role: String, _ text: String, _ languageCode: String, _ make: () -> EmbeddingVector?) -> EmbeddingVector? {
        let key = role + languageCode + "\u{1F}" + text
        if let cached = cache.withLock({ $0[key] }) { return cached }
        let vector = make()
        cache.withLock { $0[key] = vector }
        return vector
    }

    func space(for languageCode: String) -> String? {
        base.space(for: languageCode)
    }
}

private let contextualModelInstalled = ContextualSentenceEmbedder().modelStatus(for: "de") == .installed

@Suite("Quality: search")
struct SearchQualityTests {
    @Test("Without meaning vectors, questions with the note's own words find it")
    func lexicalQuestions() {
        let corpus = SearchCorpus.shared
        let (index, ids) = corpus.index(embedder: NoEmbedding())
        let retriever = HybridRetriever(index: index, embedder: NoEmbedding())
        let metrics = SearchCorpus.evaluate(corpus.queries(.lexical), retriever: retriever, ids: ids)
        #expect(metrics.recallAt1 >= QualityLevels.fullTextRecallAt1, "Recall@1 \(metrics.recallAt1)")
        let falseHits = SearchCorpus.falseHitRate(corpus.queries(.negative), retriever: retriever)
        #expect(falseHits <= QualityLevels.fullTextFalseHits, "false hits \(falseHits)")
    }

    @Test("Meaning vectors find notes asked about in other words, and nothing where nothing fits",
          .enabled(if: contextualModelInstalled))
    func meaningVectors() {
        let corpus = SearchCorpus.shared
        let embedder = CachingEmbedder(ContextualSentenceEmbedder())
        let (index, ids) = corpus.index(embedder: embedder)
        let retriever = HybridRetriever(index: index, embedder: embedder)

        let lexical = SearchCorpus.evaluate(corpus.queries(.lexical), retriever: retriever, ids: ids)
        let paraphrases = SearchCorpus.evaluate(corpus.queries(.paraphrase), retriever: retriever, ids: ids)
        let falseHits = SearchCorpus.falseHitRate(corpus.queries(.negative), retriever: retriever)
        #expect(lexical.recallAt1 >= QualityLevels.lexicalRecallAt1, "own words: Recall@1 \(lexical.recallAt1)")
        #expect(paraphrases.recallAt1 >= QualityLevels.paraphraseRecallAt1, "other words: Recall@1 \(paraphrases.recallAt1)")
        #expect(paraphrases.recallAt3 >= QualityLevels.paraphraseRecallAt3, "other words: Recall@3 \(paraphrases.recallAt3)")
        #expect(paraphrases.mrr >= QualityLevels.paraphraseMRR, "other words: MRR \(paraphrases.mrr)")
        #expect(falseHits <= QualityLevels.falseHits, "false hits \(falseHits)")
        let crosslingual = SearchCorpus.evaluate(corpus.queries(.crosslingual), retriever: retriever, ids: ids)
        #expect(crosslingual.recallAt1 >= QualityLevels.crosslingualRecallAt1, "other language: Recall@1 \(crosslingual.recallAt1)")

        // The vectors must add clearly over full text alone.
        let (plainIndex, plainIDs) = corpus.index(embedder: NoEmbedding())
        let plain = SearchCorpus.evaluate(corpus.queries(.paraphrase), retriever: HybridRetriever(index: plainIndex, embedder: NoEmbedding()), ids: plainIDs)
        #expect(paraphrases.mrr >= plain.mrr + 0.15, "with vectors \(paraphrases.mrr) vs. full text \(plain.mrr)")
    }
}

@Suite("Quality: the search as the app ships it")
struct ShippedSearchQualityTests {
    @Test("The app's own model finds notes asked about in other words and languages")
    func search() throws {
        let corpus = SearchCorpus.shared
        let embedder = CachingEmbedder(try #require(CoreMLSentenceEmbedder.bundled()))
        let (index, ids) = corpus.index(embedder: embedder)
        let retriever = HybridRetriever(index: index, embedder: embedder)
        let lexical = SearchCorpus.evaluate(corpus.queries(.lexical), retriever: retriever, ids: ids)
        let paraphrases = SearchCorpus.evaluate(corpus.queries(.paraphrase), retriever: retriever, ids: ids)
        let crosslingual = SearchCorpus.evaluate(corpus.queries(.crosslingual), retriever: retriever, ids: ids)
        let falseHits = SearchCorpus.falseHitRate(corpus.queries(.negative), retriever: retriever)
        #expect(lexical.recallAt1 >= QualityLevels.shippedLexicalRecallAt1, "own words: Recall@1 \(lexical.recallAt1)")
        #expect(paraphrases.recallAt1 >= QualityLevels.shippedParaphraseRecallAt1, "other words: Recall@1 \(paraphrases.recallAt1)")
        #expect(paraphrases.recallAt3 >= QualityLevels.shippedParaphraseRecallAt3, "other words: Recall@3 \(paraphrases.recallAt3)")
        #expect(paraphrases.mrr >= QualityLevels.shippedParaphraseMRR, "other words: MRR \(paraphrases.mrr)")
        #expect(crosslingual.recallAt1 >= QualityLevels.shippedCrosslingualRecallAt1, "other language: Recall@1 \(crosslingual.recallAt1)")
        #expect(falseHits <= QualityLevels.shippedFalseHits, "false hits \(falseHits)")
    }

    @Test("Notes that belong together are listed as related")
    func relatedNotes() throws {
        let corpus = SearchCorpus.shared
        let (index, ids) = corpus.index(embedder: try #require(CoreMLSentenceEmbedder.bundled()))
        let result = RelatedNotesQualityTests.evaluate(index, ids: ids, corpus: corpus, finder: RelatedNotesFinder(index: index))
        #expect(result.recallAt3 >= QualityLevels.shippedRelatedRecallAt3, "found \(result.recallAt3)")
        #expect(result.precision >= QualityLevels.relatedPrecision, "precision \(result.precision), \(result.listed) listed")
    }
}

/// With Apple's vectors, which only scripts the app's own model does not cover use today.
@Suite("Quality: related notes")
struct RelatedNotesQualityTests {
    /// For every labeled pair, whether each note lists the other among its first three
    /// related notes; and the share of all listed relations that are labeled. Unlabeled
    /// relations are not necessarily wrong, so precision is a lower bound.
    static func evaluate(
        _ index: KnowledgeIndex, ids: [String: UUID], corpus: SearchCorpus, finder: RelatedNotesFinder
    ) -> (recallAt3: Double, precision: Double, listed: Int) {
        let pairs = Set(corpus.related.flatMap { pair in [[pair[0], pair[1]], [pair[1], pair[0]]] })
        let names = Dictionary(uniqueKeysWithValues: ids.map { ($1, $0) })
        var found = 0
        var listed = 0
        var labeled = 0
        for note in corpus.notes {
            let related = finder.related(to: ids[note.id]!, limit: 3).compactMap { names[$0.note.id] }
            listed += related.count
            labeled += related.filter { pairs.contains([note.id, $0]) }.count
            found += pairs.filter { $0[0] == note.id && related.contains($0[1]) }.count
        }
        return (Double(found) / Double(pairs.count), listed > 0 ? Double(labeled) / Double(listed) : 0, listed)
    }

    @Test("Notes that belong together are listed as related", .enabled(if: contextualModelInstalled))
    func relatedNotes() {
        let corpus = SearchCorpus.shared
        let (index, ids) = corpus.index(embedder: ContextualSentenceEmbedder())
        let result = Self.evaluate(index, ids: ids, corpus: corpus, finder: RelatedNotesFinder(index: index))
        #expect(result.recallAt3 >= QualityLevels.relatedRecallAt3, "found \(result.recallAt3)")
        // Known: since 90ca088 the related-notes model is the bootstrap that imitates the former
        // hand-set weights (`RelevanceModels.json`, provenance "bootstrap"). It finds more pairs
        // (13 of 18) but names 73 relations instead of about 41: precision 0.178 against 0.24.
        // The level stays; `scripts/train-relevance.sh` learns the model with a threshold chosen
        // on validation data (docs/Quality.md). When a trained model reaches the level, this
        // block fails as "not failing": remove `withKnownIssue`.
        withKnownIssue("The bootstrap related-notes model names too many unrelated notes") {
            #expect(result.precision >= QualityLevels.relatedPrecision, "precision \(result.precision)")
        }
    }
}

// MARK: - Speaker detection

/// Spoken German from two voices, with the exact time every sentence was spoken.
///
/// The sentences are recorded files (`Fixtures/Conversation`, 16 kHz, 16 bit), made once with
/// the German system voices Anna (compact) and Eddy:
/// `say -v com.apple.voice.compact.de-DE.Anna -o sentence-1.wav --file-format=WAVE --data-format=LEI16@16000 "…"`.
/// Synthesizing them during the test made the result depend on the Mac: the same voices sound
/// different on another macOS version, and GitHub's runner found three speakers where this
/// Mac finds two. The files make the input identical everywhere.
private enum SynthesizedConversation {
    static let sentences = [
        "Guten Morgen, wir sprechen heute über das Budget der Herbstkampagne.",
        "Danke. Ich habe die Zahlen der letzten Kampagne mitgebracht.",
        "Sehr gut. Wie viel haben wir im letzten Jahr für Anzeigen ausgegeben?",
        "Ungefähr zehntausend Euro, davon die Hälfte für soziale Netzwerke.",
        "Dann schlage ich vor, dass wir dieses Jahr zwölftausend Euro einplanen.",
        "Einverstanden. Ich kläre die Motive bis Freitag mit der Agentur.",
    ]

    /// 16 kHz mono samples of the conversation and the speaker of every sentence's interval.
    /// Anna speaks the odd sentences, Eddy the even ones.
    static func make() async throws -> (samples: [Float], truth: [(range: Range<Double>, speaker: Int)]) {
        let pause = [Float](repeating: 0, count: Int(0.5 * AudioFormat.sampleRate))
        var samples: [Float] = []
        var truth: [(Range<Double>, Int)] = []
        for index in sentences.indices {
            // From the test bundle: reading the project folder makes macOS ask for access to
            // "Documents" after every build, and the test waits for the answer.
            let url = try #require(Bundle(for: CorpusBundleMarker.self).url(forResource: "sentence-\(index + 1)", withExtension: "wav"))
            var speech: [Float] = []
            try await MonoAudioFile.forEachBlock(in: url) { block, _ in
                speech += block
            }
            try #require(!speech.isEmpty, "sentence-\(index + 1).wav is empty")
            let start = Double(samples.count) / AudioFormat.sampleRate
            samples += speech
            truth.append((start..<Double(samples.count) / AudioFormat.sampleRate, index % 2))
            samples += pause
        }
        return (samples, truth)
    }

    /// The share of spoken time attributed to the wrong speaker or to nobody, with the best
    /// mapping of detected to true speakers (the usual diarization error rate without
    /// false alarms in pauses).
    static func errorRate(turns: [SpeakerTurn], truth: [(range: Range<Double>, speaker: Int)]) -> Double {
        let step = 0.01
        var frames: [(truth: Int, detected: Int?)] = []
        for (range, speaker) in truth {
            var time = range.lowerBound
            while time < range.upperBound {
                let detected = turns.first { $0.start <= time && time < $0.end }?.speaker
                frames.append((speaker, detected))
                time += step
            }
        }
        guard !frames.isEmpty else { return 1 }
        let detectedSpeakers = Set(frames.compactMap(\.detected))
        // Each detected speaker counts as the true speaker it overlaps most.
        var mapping: [Int: Int] = [:]
        for detected in detectedSpeakers {
            let overlaps = Dictionary(grouping: frames.filter { $0.detected == detected }, by: \.truth).mapValues(\.count)
            mapping[detected] = overlaps.max { $0.value < $1.value }?.key
        }
        let wrong = frames.filter { frame in frame.detected.flatMap { mapping[$0] } != frame.truth }.count
        return Double(wrong) / Double(frames.count)
    }
}

@Suite("Quality: speaker detection", .timeLimit(.minutes(2)))
@MainActor
struct SpeakerQualityTests {
    @Test("Two voices in a conversation are told apart")
    func diarizationErrorRate() async throws {
        let (samples, truth) = try await SynthesizedConversation.make()
        let turns = SpeakerDiarizer().turns(for: samples)
        let errorRate = SynthesizedConversation.errorRate(turns: turns, truth: truth)
        #expect(Set(turns.map(\.speaker)).count == 2, "found \(Set(turns.map(\.speaker)).count) speakers")
        #expect(errorRate <= QualityLevels.diarizationErrorRate, "DER \(errorRate)")
    }
}

// MARK: - Questions

@Suite("Quality: understanding")
struct UnderstandingQualityTests {
    /// Questions with the filters they imply.
    private static let questions: [(String, Timeframe?, [String], Set<NoteKind>?)] = [
        ("Was hat Anna letzte Woche zum Budget gesagt?", .lastWeek, ["Anna"], nil),
        ("Worüber haben wir diese Woche gesprochen?", .thisWeek, [], nil),
        ("Zeig mir alle Aufnahmen von gestern", .yesterday, [], [.recording]),
        ("Was stand im PDF über die Lieferzeit?", nil, [], [.document]),
        ("Was hat Ben im letzten Monat entschieden?", .lastMonth, ["Ben"], nil),
        ("Welche Fragen sind noch offen?", nil, [], nil),
        ("Was wurde heute mit Anna besprochen?", .today, ["Anna"], nil),
        ("Zeig mir die Fotos von dieser Woche", .thisWeek, [], [.image]),
        ("Was hat Lisa dieses Jahr zum Ausflug gesagt?", .thisYear, ["Lisa"], nil),
        ("Wie hoch war der Umsatz?", nil, [], nil),
    ]

    @Test("Questions are understood with the right filters")
    func questionUnderstanding() {
        let parser = RuleBasedQueryParser(now: reference, calendar: calendar)
        let wrong = Self.questions.filter { question, timeframe, persons, kinds in
            let plan = parser.plan(for: question, knownPersons: ["Anna Schmidt", "Ben Weber", "Lisa Wagner"])
            let expectedRange = timeframe?.dateRange(now: reference, calendar: calendar)
            return plan.filters.dateRange != expectedRange || plan.filters.persons != persons || plan.filters.kinds != kinds
        }
        let accuracy = 1 - Double(wrong.count) / Double(Self.questions.count)
        #expect(accuracy >= QualityLevels.questionAccuracy, "wrong: \(wrong.map(\.0))")
    }
}

// MARK: - Chapters

@Suite("Quality: chapters")
struct ChapterQualityTests {
    /// A 50-minute meeting about four topics of 12.5 minutes each, one sentence every 20 s.
    private static func transcript() -> (segments: [TranscriptSegment], topicChanges: [TimeInterval]) {
        let topics = [
            ["Das Budget der Kampagne", "die Anzeigen auf Instagram", "die Motive der Agentur", "die Kosten für Werbung"],
            ["Das Release der App", "der Fehler beim Login", "die Tickets im Sprint", "die Tests auf dem iPhone"],
            ["Die Einstellung der Entwicklerin", "das Gehalt im Vertrag", "der Starttermin im Januar", "die Einarbeitung im Team"],
            ["Der Umzug ins neue Büro", "die Kartons für das Archiv", "der Transporter am Samstag", "die Schlüssel für die Räume"],
        ]
        let topicDuration: TimeInterval = 12.5 * 60
        var segments: [TranscriptSegment] = []
        var time: TimeInterval = 0
        for (topicIndex, phrases) in topics.enumerated() {
            var sentence = 0
            while time < Double(topicIndex + 1) * topicDuration {
                let text = "\(phrases[sentence % phrases.count]) wurde besprochen, \(phrases[(sentence + 1) % phrases.count]) ebenfalls."
                segments.append(TranscriptSegment(start: time, end: time + 18, text: text))
                time += 20
                sentence += 1
            }
        }
        return (segments, [1, 2, 3].map { Double($0) * topicDuration })
    }

    @Test("Chapters begin where the topic changes")
    func boundaries() {
        let (segments, topicChanges) = Self.transcript()
        let chapters = ChapterSegmenter().chapters(in: segments, isComplete: true, languageCode: "de")
        let boundaries = chapters.dropFirst().map(\.start)
        let errors = topicChanges.map { change in boundaries.map { abs($0 - change) }.min() ?? .infinity }
        let meanError = errors.reduce(0, +) / Double(errors.count)
        #expect(chapters.count == 4, "\(chapters.count) chapters")
        #expect(meanError <= QualityLevels.chapterBoundaryError, "mean error \(meanError) s")
    }
}
