//
//  LiveTranscriptLayoutTests.swift
//  NotifyAITests
//

import Foundation
@testable import NotifyAI
@testable import NotifyAICore
@testable import NotifyAIRecording
import Testing

@Suite("Live transcript layout")
struct LiveTranscriptLayoutTests {
    private func phrase(_ text: String, _ start: TimeInterval, _ end: TimeInterval) -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, text: text)
    }

    private func paragraphs(_ layout: LiveTranscriptLayout) -> [String] {
        layout.items.compactMap { item in
            if case .paragraph(_, let text) = item { text } else { nil }
        }
    }

    @Test("Phrases flow into one paragraph until a pause")
    func paragraphsAtPauses() {
        let layout = LiveTranscriptLayout(segments: [
            phrase("Guten Morgen.", 0, 1.2),
            phrase("Wir fangen an.", 1.5, 2.8),
            phrase("Erstes Thema ist das Budget.", 6.0, 8.0),
            phrase("Es reicht nicht.", 8.4, 9.5),
        ], notes: [])
        #expect(paragraphs(layout) == ["Guten Morgen. Wir fangen an."])
        #expect(layout.openParagraph == "Erstes Thema ist das Budget. Es reicht nicht.")
        #expect(layout.lastSegmentEnd == 9.5)
    }

    @Test("A long paragraph ends at the next sentence end")
    func longParagraphs() {
        let sentence = String(repeating: "Wort ", count: 90).trimmingCharacters(in: .whitespaces) + "."
        let layout = LiveTranscriptLayout(segments: [
            phrase(sentence, 0, 30),
            phrase("Danach geht es weiter", 30.2, 32),
            phrase("ohne Pause.", 32.1, 33),
        ], notes: [])
        #expect(paragraphs(layout) == [sentence])
        #expect(layout.openParagraph == "Danach geht es weiter ohne Pause.")
    }

    @Test("A note stays after the text that was final when it was written")
    func notesBetweenParagraphs() {
        let note = LiveNote(time: 2.5, text: "Budget prüfen", anchor: 1)
        let layout = LiveTranscriptLayout(segments: [
            phrase("Das Budget ist knapp.", 0, 2),
            phrase("Wir müssen sparen.", 2.2, 3.5),
        ], notes: [note])
        #expect(layout.items == [
            .paragraph(id: layout.items[0].id, text: "Das Budget ist knapp."),
            .note(note),
        ])
        #expect(layout.openParagraph == "Wir müssen sparen.")
        #expect(layout.trailingNotes.isEmpty)
    }

    @Test("Notes after the last final text come after the open paragraph; what is spoken next starts below them")
    func trailingNotes() {
        let note = LiveNote(time: 4, text: "Rückfrage", anchor: 1)
        let layout = LiveTranscriptLayout(segments: [phrase("Das Budget ist knapp.", 0, 2)], notes: [note])
        #expect(layout.openParagraph == "Das Budget ist knapp.")
        #expect(layout.trailingNotes == [note])
        #expect(layout.volatileStartsParagraph(at: 2.1))
    }

    @Test("The hypothesis continues the open paragraph unless a pause came before it")
    func volatileContinuation() {
        let layout = LiveTranscriptLayout(segments: [phrase("Hallo.", 0, 1)], notes: [])
        #expect(!layout.volatileStartsParagraph(at: 1.4))
        #expect(!layout.volatileStartsParagraph(at: nil))
        #expect(layout.volatileStartsParagraph(at: 3.5))
        #expect(LiveTranscriptLayout(segments: [], notes: []).volatileStartsParagraph(at: 0))
    }

    @Test("Paragraphs keep their identity while the transcript grows")
    func stableIdentity() {
        var segments = [phrase("Eins.", 0, 1), phrase("Zwei.", 5, 6)]
        let before = LiveTranscriptLayout(segments: segments, notes: [])
        segments.append(phrase("Drei.", 6.2, 7))
        let after = LiveTranscriptLayout(segments: segments, notes: [])
        #expect(before.items.first?.id == after.items.first?.id)
        #expect(after.openParagraph == "Zwei. Drei.")
    }

    @Test("The compact panel lays out only its recent part")
    func recentPart() {
        let segments = [phrase("Alt.", 0, 1), phrase("Neu.", 5, 6)]
        let note = LiveNote(time: 5.5, text: "Neu notiert", anchor: 2)
        let layout = LiveTranscriptLayout(segments: segments[1...], notes: [note], firstSegmentIndex: 1)
        #expect(layout.items.isEmpty)
        #expect(layout.openParagraph == "Neu.")
        #expect(layout.trailingNotes == [note])
    }
}

@Suite("New words of a hypothesis")
struct HypothesisSplitTests {
    @Test("Words the previous hypothesis showed stay; only the new ones fade in")
    func growing() {
        let split = HypothesisSplit(previous: "Wir sollten das", current: "Wir sollten das Budget prüfen")
        #expect(split.stable == "Wir sollten das")
        #expect(split.fresh == " Budget prüfen")
        #expect(split.full == "Wir sollten das Budget prüfen")
    }

    @Test("A word the recognizer completed counts as new")
    func revisedWord() {
        let split = HypothesisSplit(previous: "Das Bud", current: "Das Budget")
        #expect(split.stable == "Das")
        #expect(split.fresh == " Budget")
    }

    @Test("A new hypothesis is new as a whole")
    func fresh() {
        let split = HypothesisSplit(previous: "", current: "Neuer Satz")
        #expect(split.stable.isEmpty)
        #expect(split.fresh == "Neuer Satz")
    }
}
