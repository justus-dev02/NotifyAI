//
//  SummarizationTests.swift
//  NotifyAITests
//

import Foundation
@testable import NotifyAI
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
import Testing

@Suite("Text chunking")
struct TextChunkerTests {
    @Test("Short text stays in one chunk")
    func shortText() async {
        let chunker = TextChunker(budget: 100)
        #expect(await chunker.chunks(of: "Ein kurzer Satz.") == ["Ein kurzer Satz."])
    }

    @Test("Long text is split at sentence boundaries within the budget")
    func splitsAtSentences() async {
        let sentences = (1...40).map { "Dies ist Satz Nummer \($0) mit etwas zusätzlichem Inhalt." }
        let text = sentences.joined(separator: " ")
        let chunker = TextChunker(budget: 60)
        let chunks = await chunker.chunks(of: text)

        #expect(chunks.count > 1)
        for chunk in chunks {
            #expect(await TextChunker.estimatedTokens(chunk) <= 60 + 2)
            #expect(chunk.hasSuffix("."))
        }
        // Nothing is lost or duplicated.
        #expect(chunks.joined(separator: " ") == text)
    }

    @Test("A sentence longer than the budget is split at word boundaries")
    func splitsLongSentence() async {
        let text = Array(repeating: "Wort", count: 300).joined(separator: " ")
        let chunks = await TextChunker(budget: 50).chunks(of: text)
        #expect(chunks.count > 1)
        #expect(chunks.joined(separator: " ") == text)
    }
}

@Suite("Extractive summary")
struct ExtractiveSummarizerTests {
    private let transcript = """
    Guten Morgen zusammen, heute geht es um den Relaunch der Website. \
    Wir haben beschlossen, den Launch auf den ersten Oktober zu legen. \
    Anna übernimmt die Abstimmung mit der Agentur bis Freitag. \
    Das Budget für die Kampagne ist noch unklar. \
    Die neue Startseite hat im Test deutlich besser abgeschnitten als die alte Startseite. \
    Mit dem Hosting gibt es kein Problem. \
    Wer kümmert sich um die Übersetzungen?
    """

    private func summarize(_ text: String) async throws -> NoteSummary {
        let request = SummaryRequest(text: text, language: .german, focus: .meeting, kind: .recording, markedPassages: [])
        return try await ExtractiveSummarizer().summarize(request) { _ in }
    }

    @Test("Decisions and open questions are recognised")
    func categories() async throws {
        let summary = try await summarize(transcript)
        #expect(summary.source == .extractive)
        #expect(summary.decisions.contains { $0.contains("beschlossen") })
        #expect(summary.openQuestions.contains { $0.contains("unklar") })
        #expect(summary.openQuestions.contains { $0.hasSuffix("?") })
    }

    @Test("Negated cues are ignored")
    func negation() async throws {
        let summary = try await summarize(transcript)
        #expect(!summary.openQuestions.contains { $0.contains("kein Problem") })
    }

    @Test("Key points keep the original order")
    func order() async throws {
        let summary = try await summarize(transcript)
        let positions = summary.keyPoints.compactMap { transcript.range(of: $0)?.lowerBound }
        #expect(positions == positions.sorted())
    }

    @Test("Empty input throws")
    func emptyInput() async {
        await #expect(throws: SummarizationError.self) {
            try await summarize("  ")
        }
    }
}

@Suite("Summary outline")
struct SummaryOutlineTests {
    @Test("The extractive outline follows the text in order, one part per stretch, each with a sentence of its own")
    func extractiveOutline() async throws {
        let sentences = (0..<24).map { index in
            switch index / 8 {
            case 0: "Die Website bekommt im Oktober eine neue Startseite mit klarer Navigation, Satz \(index)."
            case 1: "Das Budget der Kampagne steigt auf achtzehntausend Euro für Anzeigen, Satz \(index)."
            default: "Die Agentur liefert die Motive für die Kampagne erst im November, Satz \(index)."
            }
        }
        let request = SummaryRequest(text: sentences.joined(separator: " "), language: .german, focus: .meeting, kind: .document, markedPassages: [])
        let summary = try await ExtractiveSummarizer().summarize(request) { _ in }
        #expect(summary.outline.count == 3)
        #expect(summary.outline.allSatisfy { !$0.title.isEmpty })
        #expect(summary.outline[0].text.contains("Startseite"))
        #expect(summary.outline[1].text.contains("Budget"))
        #expect(summary.outline[2].text.contains("Motive"))
    }

    @Test("A short text gets no outline")
    func shortText() async throws {
        let text = "Die Website startet im Oktober. Das Budget ist offen."
        let request = SummaryRequest(text: text, language: .german, focus: .meeting, kind: .document, markedPassages: [])
        #expect(try await ExtractiveSummarizer().summarize(request) { _ in }.outline.isEmpty)
    }

    @Test("Outline items the text does not describe are dropped; fair paraphrases stay")
    func grounding() {
        let text = "Wir sprechen über den Relaunch der Website. Das Budget liegt bei 18.000 Euro. Die Agentur liefert im November."
        let summary = NoteSummary(
            overview: "Relaunch",
            outline: [
                SummaryOutlineItem(title: "Relaunch", text: "Das Team bespricht den Relaunch der Website."),
                SummaryOutlineItem(title: "Kosten", text: "Für das Budget sind 18.000 Euro eingeplant."),
                SummaryOutlineItem(title: "Personal", text: "Zwei neue Entwickler werden eingestellt."),
            ],
            source: .appleIntelligence
        )
        let grounded = SummaryGrounding(text: text, languageCode: "de").apply(to: summary)
        #expect(grounded.outline.map(\.title) == ["Relaunch", "Kosten"])
    }

    @Test("Summaries without an outline still decode, and the outline is exported as the timeline")
    func decodingAndExport() throws {
        let old = #"{"overview":"Alt","keyPoints":["Punkt"],"decisions":[],"openQuestions":[],"topics":[],"source":"extractive","createdAt":0}"#
        let decoded = try JSONDecoder().decode(NoteSummary.self, from: Data(old.utf8))
        #expect(decoded.outline.isEmpty)
        #expect(decoded.keyPoints == ["Punkt"])

        var summary = NoteSummary(overview: "Neu", outline: [SummaryOutlineItem(title: "Budget", text: "18.000 Euro.")], source: .appleIntelligence)
        summary = try JSONDecoder().decode(NoteSummary.self, from: JSONEncoder().encode(summary))
        #expect(summary.outlineLines == ["Budget: 18.000 Euro."])
        #expect(KnowledgeIndexBuilder.summaryText(summary).contains("Verlauf: Budget: 18.000 Euro."))
    }
}

@Suite("Summarizer selection")
struct SummarizationServiceTests {
    /// Enough content for the language model; a nearly empty text never reaches it.
    private let request = SummaryRequest(
        text: "Anna stellt das Budget der Herbstkampagne vor. Ben übernimmt die Abstimmung mit der Agentur bis Freitag.",
        language: .german,
        focus: .general,
        kind: .document,
        markedPassages: []
    )

    @Test("The language model is used when available")
    func usesLanguageModel() async throws {
        let service = SummarizationService(
            languageModel: MockSummarizer(),
            fallback: MockSummarizer(result: NoteSummary(overview: "Fallback", source: .extractive)),
            availability: { _ in .available }
        )
        let summary = try await service.summarize(request) { _ in }
        #expect(summary.source == .appleIntelligence)
    }

    @Test("Unavailability falls back and explains why")
    func fallbackWhenUnavailable() async throws {
        let service = SummarizationService(
            languageModel: MockSummarizer(),
            fallback: MockSummarizer(result: NoteSummary(overview: "Fallback", source: .extractive)),
            availability: { _ in .unavailable(reason: "Nicht aktiviert.") }
        )
        let summary = try await service.summarize(request) { _ in }
        #expect(summary.source == .extractive)
        #expect(summary.fallbackReason == "Nicht aktiviert.")
    }

    @Test("A failing language model falls back instead of failing the note")
    func fallbackOnError() async throws {
        let service = SummarizationService(
            languageModel: MockSummarizer(error: TestError()),
            fallback: MockSummarizer(result: NoteSummary(overview: "Fallback", source: .extractive)),
            availability: { _ in .available }
        )
        let summary = try await service.summarize(request) { _ in }
        #expect(summary.source == .extractive)
        #expect(summary.fallbackReason != nil)
    }
}
