//
//  ContentQualityTests.swift
//  NotifyAITests
//
//  What keeps made-up content out of notes: transcript text without speech in the audio,
//  summaries of nearly empty transcripts, tasks and decisions the text does not support,
//  placeholder owners, and repeated markers.
//

import Foundation
@testable import NotifyAIAudio
@testable import NotifyAICore
@testable import NotifyAIExport
@testable import NotifyAIIntegrations
@testable import NotifyAIKnowledge
@testable import NotifyAILibrary
@testable import NotifyAINeuralModels
@testable import NotifyAIProcessing
@testable import NotifyAIRecording
@testable import NotifyAIServices
@testable import NotifyAISettings
@testable import NotifyAISpeakers
@testable import NotifyAISummarization
@testable import NotifyAISupport
@testable import NotifyAITranscription
import Synchronization
import Testing

// MARK: - Transcript against audio

@Suite("Transcript verification against the audio")
struct TranscriptVerificationTests {
    /// 30 s: background noise, a voice from 10 to 14 s, noise again.
    private func evidence() -> SpeechEvidence {
        let samples = Signal.noise(seconds: 10, amplitude: 0.003)
            + Signal.voice(seconds: 4, frequency: 150, overtoneDecay: 0.7)
            + Signal.noise(seconds: 16, amplitude: 0.003)
        return SpeechEvidence(levels: SpeechEvidence.levels(of: samples))
    }

    @Test("Text over background noise is removed, text over speech is kept")
    func silenceHallucinations() {
        let segments = [
            TranscriptSegment(start: 0, end: 9, text: "Vielen Dank."),
            TranscriptSegment(start: 10, end: 14, text: "Wir starten das Budget im Oktober."),
            TranscriptSegment(start: 15, end: 22, text: "Vielen Dank."),
            TranscriptSegment(start: 22, end: 29, text: "Untertitel im Auftrag des ZDF"),
        ]
        let verified = TranscriptVerifier().verify(segments, against: evidence())
        #expect(verified.map(\.text) == ["Wir starten das Budget im Oktober."])
    }

    @Test("A typical phrase that was really said is kept")
    func realThanks() {
        let segments = [TranscriptSegment(start: 10.5, end: 13.5, text: "Vielen Dank.")]
        #expect(TranscriptVerifier().verify(segments, against: evidence()).count == 1)
    }

    @Test("A recording of silence keeps no text at all")
    func onlySilence() {
        let silence = SpeechEvidence(levels: SpeechEvidence.levels(of: Signal.noise(seconds: 60, amplitude: 0.003)))
        let segments = stride(from: 0.0, to: 60, by: 22.5).map {
            TranscriptSegment(start: $0, end: min(60, $0 + 20), text: "Vielen Dank.")
        }
        #expect(TranscriptVerifier().verify(segments, against: silence).isEmpty)
    }

    @Test("Phrases are compared without case, punctuation and spacing")
    func normalization() {
        #expect(TranscriptVerifier.normalized("  Vielen   Dank! ") == "vielen dank")
        #expect(TranscriptVerifier.typicalHallucinations.contains(TranscriptVerifier.normalized("Untertitel der Amara.org-Community")))
    }
}

// MARK: - Summaries

@Suite("Summary grounding")
struct SummaryGroundingTests {
    private let transcript = "Anna schickt die Folien bis Freitag an Ben. Wir haben das Budget für die Kampagne auf 12.000 Euro festgelegt."

    @Test("Tasks, decisions and questions the text does not support are removed")
    func inventedItems() {
        let summary = NoteSummary(
            overview: "Planung",
            decisions: ["Budget der Kampagne auf 12.000 Euro festgelegt", "Zustimmung zu den neuen Zeitplänen"],
            actionItems: [
                ActionItem(task: "Folien an Ben schicken", owner: "Anna", due: "Freitag"),
                ActionItem(task: "Umsetzung der nächsten Schritte"),
            ],
            openQuestions: ["Unklarheiten bei der Ressourcenplanung"],
            source: .appleIntelligence
        )
        let grounded = SummaryGrounding(text: transcript, languageCode: "de").apply(to: summary)
        #expect(grounded.actionItems.map(\.task) == ["Folien an Ben schicken"])
        #expect(grounded.decisions == ["Budget der Kampagne auf 12.000 Euro festgelegt"])
        #expect(grounded.openQuestions.isEmpty)
    }

    @Test("Placeholders written instead of an owner or deadline are removed", arguments: [
        "nicht angegeben", "keine", "Keine Angabe", "n/a", "unknown", "–", " ",
    ])
    func placeholders(value: String) {
        #expect(SummaryGrounding.cleaned(value) == nil)
    }

    @Test("Real owners and deadlines are kept")
    func realFields() {
        #expect(SummaryGrounding.cleaned("Anna") == "Anna")
        #expect(SummaryGrounding.cleaned("bis Freitag") == "bis Freitag")
    }

    @Test("A nearly empty transcript is not handed to the language model")
    func thinContent() async throws {
        let counting = CountingSummarizer()
        let service = SummarizationService(languageModel: counting, fallback: ExtractiveSummarizer(), availability: { _ in .available })
        let request = SummaryRequest(text: "Vielen Dank. Vielen Dank.", language: .german, focus: .meeting, kind: .recording, markedPassages: [])
        #expect(SummarizationService.isTooThin(request))

        let summary = try await service.summarize(request) { _ in }
        #expect(counting.calls == 0)
        #expect(summary.actionItems.isEmpty)
        #expect(summary.decisions.isEmpty)
        #expect(summary.processingNotes.contains { $0.contains("zu wenig Inhalt") })
    }

    @Test("The simple summary takes only commitments and assigned obligations as tasks")
    func extractiveTasks() async throws {
        let text = """
        Das muss man ehrlich sagen, die Präsentation war sehr gelungen. \
        Ich kümmere mich um die Einladung zur nächsten Sitzung. \
        Wir müssen das Angebot bis Freitag an den Kunden schicken. \
        Die Zahlen sollen im Bericht vollständig erscheinen.
        """
        let request = SummaryRequest(text: text, language: .german, focus: .meeting, kind: .document, markedPassages: [])
        let summary = try await ExtractiveSummarizer().summarize(request) { _ in }
        #expect(summary.actionItems.map(\.task) == [
            "Ich kümmere mich um die Einladung zur nächsten Sitzung.",
            "Wir müssen das Angebot bis Freitag an den Kunden schicken.",
        ])
    }
}

@Suite("Quotes of summary statements")
struct StatementQuoteTests {
    /// From a real recording: a question about Söder, a commitment and small talk.
    private let transcript = """
    Speaker 1: Die Landes- und die Gemeindedatei habe ich nochmal heruntergeladen und minimal angepasst.
    Speaker 2: Aber Markus Söder bleibt dann doch noch länger erhalten, oder nicht?
    Speaker 1: Ja, das hatte ich auch gelesen.
    Speaker 2: Ich schreib mir mal Mittwoch auf. Aber Mittwoch ist es fertig.
    Speaker 1: Hast du das mit Brasilien mitbekommen?
    """

    private func grounded(_ summary: NoteSummary) -> NoteSummary {
        SummaryGrounding(text: transcript, languageCode: "de").apply(to: summary)
    }

    @Test("A key point stays when its quote is in the text and it says what the quote says")
    func quotedKeyPoints() {
        let summary = grounded(NoteSummary(
            overview: "",
            keyPoints: [
                "Die Dateien des Landes und der Gemeinden wurden angepasst.",
                "Das Projekt hat eine gewisse Reichweite erreicht.",
                "Die Website wurde für die Wahl in Sachsen-Anhalt neu gestaltet.",
            ],
            source: .appleIntelligence,
            evidence: [
                "Die Dateien des Landes und der Gemeinden wurden angepasst.": "Die Landes- und die Gemeindedatei habe ich nochmal heruntergeladen und minimal angepasst",
                // A quote that is nowhere in the text.
                "Das Projekt hat eine gewisse Reichweite erreicht.": "Das Projekt hat jetzt eine gewisse Reichweite",
                // A real quote does not vouch for a statement about something else.
                "Die Website wurde für die Wahl in Sachsen-Anhalt neu gestaltet.": "Ja, das hatte ich auch gelesen.",
            ]
        ))
        #expect(summary.keyPoints == ["Die Dateien des Landes und der Gemeinden wurden angepasst."])
        #expect(Array(summary.evidence.keys) == ["Die Dateien des Landes und der Gemeinden wurden angepasst."])
    }

    @Test("A question is not turned into a fact or a decision")
    func questionsStayQuestions() {
        let quote = "Aber Markus Söder bleibt dann doch noch länger erhalten, oder nicht?"
        let summary = grounded(NoteSummary(
            overview: "",
            keyPoints: ["Markus Söder bleibt als Ministerpräsident erhalten.", "Speaker 2 fragt, ob Markus Söder länger erhalten bleibt."],
            decisions: ["Markus Söder bleibt erhalten."],
            openQuestions: ["Bleibt Markus Söder länger erhalten?"],
            source: .appleIntelligence,
            evidence: [
                "Markus Söder bleibt als Ministerpräsident erhalten.": quote,
                "Speaker 2 fragt, ob Markus Söder länger erhalten bleibt.": quote,
                "Markus Söder bleibt erhalten.": quote,
                "Bleibt Markus Söder länger erhalten?": quote,
            ]
        ))
        #expect(summary.keyPoints == ["Speaker 2 fragt, ob Markus Söder länger erhalten bleibt."])
        #expect(summary.decisions.isEmpty)
        #expect(summary.openQuestions == ["Bleibt Markus Söder länger erhalten?"])
    }

    @Test("Without a quote a statement needs its own words in one passage, and a question there counts too")
    func statementsWithoutQuote() {
        let summary = grounded(NoteSummary(
            overview: "",
            keyPoints: ["Markus Söder bleibt länger erhalten.", "Die CDU sucht nach alternativen Ministerpräsidenten."],
            decisions: ["Mittwoch ist es fertig."],
            source: .appleIntelligence
        ))
        #expect(summary.keyPoints.isEmpty)
        #expect(summary.decisions == ["Mittwoch ist es fertig."])
    }

    @Test("A quote also vouches for a statement about its neighbouring sentence and for parts of compounds")
    func quoteContext() {
        let text = """
        Speaker 1: Soll ich gleich die beiden Dateien für Sachsen-Anhalt auch mit pushen oder brauchst du die nicht?
        Speaker 1: Die Landes und die Gemeindedatei. Achso, ich habe die nochmal gedonloadet und minimal angepasst.
        """
        let statement = "Die Dateien für Sachsen-Anhalt wurden aktualisiert."
        let summary = SummaryGrounding(text: text, languageCode: "de").apply(to: NoteSummary(
            overview: "",
            keyPoints: [statement],
            source: .appleIntelligence,
            evidence: [statement: "Die Landes und die Gemeindedatei. Achso, ich habe die nochmal gedonloadet und minimal angepasst."]
        ))
        #expect(summary.keyPoints == [statement])
    }

    @Test("Without a quote, an answer in the text counts before a question with the same words")
    func answerBeforeQuestion() {
        let text = "Pushen wir die Dateien für Sachsen-Anhalt? Ja, die Dateien für Sachsen-Anhalt pushen wir."
        let summary = SummaryGrounding(text: text, languageCode: "de").apply(to: NoteSummary(
            overview: "",
            decisions: ["Die Dateien für Sachsen-Anhalt werden gepusht."],
            source: .appleIntelligence
        ))
        #expect(summary.decisions == ["Die Dateien für Sachsen-Anhalt werden gepusht."])
    }

    @Test("A question split over two lines of the transcript still counts as a question")
    func questionOverTwoLines() {
        let text = """
        Speaker 2: Aber Markus Söder bleibt dann doch noch länger erhalten, oder
        Speaker 1: nicht? als Ministerpräsident oder als...
        Speaker 2: Ich habe heute wählen lassen.
        """
        let summary = SummaryGrounding(text: text, languageCode: "de").apply(to: NoteSummary(
            overview: "",
            keyPoints: ["Markus Söder bleibt als Ministerpräsident erhalten."],
            decisions: ["Markus Söder bleibt Ministerpräsident."],
            source: .appleIntelligence
        ))
        #expect(summary.keyPoints.isEmpty)
        #expect(summary.decisions.isEmpty)
    }

    @Test("Questions are recognized by their mark or their tag", arguments: [
        ("Bleibt Söder länger?", true),
        ("Söder bleibt dann doch noch länger erhalten, oder", true),
        ("Das passt so, ne", true),
        ("Das ist es, oder nicht.", true),
        ("Mittwoch ist es fertig.", false),
        ("Wir nehmen entweder Chrome oder Safari.", false),
    ])
    func questionTags(sentence: String, isQuestion: Bool) {
        #expect(SummaryGrounding.isQuestion(sentence) == isQuestion)
    }

    @Test("The model's quotes become the summary's evidence")
    func quotesOfTheModel() {
        let generated = GeneratedSummary(
            title: "Titel",
            overview: "",
            keyPoints: [
                GeneratedStatement(quote: " Aber Mittwoch ist es fertig. ", text: "Fertig bis Mittwoch."),
                GeneratedStatement(quote: "", text: "Ohne Zitat."),
            ],
            decisions: [],
            actionItems: [],
            openQuestions: [GeneratedStatement(quote: "Hast du das mit Brasilien mitbekommen?", text: "")],
            topics: [],
            keywords: []
        )
        let summary = generated.noteSummary()
        #expect(summary.keyPoints == ["Fertig bis Mittwoch.", "Ohne Zitat."])
        #expect(summary.openQuestions.isEmpty)
        #expect(summary.evidence == ["Fertig bis Mittwoch.": "Aber Mittwoch ist es fertig."])
    }

    @Test("Statements made from notes take the quotes of the noted statements")
    func quotesFromNotes() async throws {
        let quote = "Anna übernimmt die nächsten Schritte bis Freitag"
        let responder = ScriptedResponder { type, _ in
            if type == PartialNotes.self { return Scripted.notes(["Anna kümmert sich um das Budget."], quote: quote) }
            return Scripted.generatedSummary(keyPoints: ["Anna kümmert sich bis Freitag um das Budget.", "Der Messestand wird abgesagt."])
        }
        let text = Scripted.transcript(tokens: 4_000, topic: "das Budget")
        let summary = try await FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens)
            .summarize(Scripted.request(text)) { _ in }

        #expect(responder.recorded.count > 2)
        // The quotes stay out of the model's context.
        #expect(!responder.recorded.contains { $0.prompt.contains("übernimmt die nächsten Schritte bis Freitag\"") })
        #expect(summary.evidence == ["Anna kümmert sich bis Freitag um das Budget.": quote])
    }

    @Test("The summary of a long recording takes the quotes of its chapters")
    func quotesFromChapters() async throws {
        let responder = ScriptedResponder { _, _ in
            Scripted.generatedSummary(keyPoints: ["Die Gemeindedatei wurde angepasst.", "Brasilien hat knapp gewählt."])
        }
        let chapters = [
            TimedDigest(start: 0, end: 600, digest: ChapterDigest(
                title: "Dateien", overview: "", keyPoints: ["Gemeindedatei angepasst."], source: .appleIntelligence,
                evidence: ["Gemeindedatei angepasst.": "Die Gemeindedatei habe ich minimal angepasst."]
            )),
            // The extractive fallback's statements are the transcript's own sentences.
            TimedDigest(start: 600, end: 1_200, digest: ChapterDigest(
                title: "Wahl", overview: "", keyPoints: ["Die Wahl in Brasilien war aber echt knapp."], source: .extractive
            )),
        ]
        let summary = try await FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens)
            .combine(chapters, request: Scripted.request("")) { _ in }
        #expect(summary.evidence == [
            "Die Gemeindedatei wurde angepasst.": "Die Gemeindedatei habe ich minimal angepasst.",
            "Brasilien hat knapp gewählt.": "Die Wahl in Brasilien war aber echt knapp.",
        ])
    }
}

/// Counts calls; never expected to be asked for a thin transcript.
private final class CountingSummarizer: Summarizer {
    private let count = Mutex(0)

    var calls: Int { count.withLock { $0 } }

    func summarize(_ request: SummaryRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> NoteSummary {
        count.withLock { $0 += 1 }
        return NoteSummary(overview: "Erfunden", actionItems: [ActionItem(task: "Erfunden")], source: .appleIntelligence)
    }
}

// MARK: - Markers

@Suite("Repeated markers")
struct RepeatedMarkerTests {
    @Test("A second marker at the same moment is not added")
    func duplicates() {
        let markers = [Marker(time: 0)]
            .adding(Marker(time: 0))
            .adding(Marker(time: 0.6))
            .adding(Marker(time: 12))
        #expect(markers.map(\.time) == [0, 12])
    }
}
