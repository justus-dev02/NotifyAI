//
//  UserNotesTests.swift
//  NotifyAITests
//
//  The notes the user writes themselves, usually while recording: stored on the note, kept
//  by the migration, taken into account by the summary (prompt, fact check, tasks, fallback),
//  exported and found by the search.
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
@testable import NotifyAIPersistence
@testable import NotifyAIProcessing
@testable import NotifyAIRecording
@testable import NotifyAIServices
@testable import NotifyAISettings
@testable import NotifyAISpeakers
@testable import NotifyAISummarization
@testable import NotifyAISupport
@testable import NotifyAITranscription
import SwiftData
import Testing

// MARK: - Lines

@Suite("User notes: lines")
struct UserNoteLinesTests {
    @Test("Each non-empty line is one statement, without list markers")
    func lines() {
        let notes = "  Budget 12k  \n\n- Angebot an Frau Berger schicken\n• Termin klären?\n1. Rückruf\n2) Mail\n"
        #expect(UserNotes.lines(of: notes) == ["Budget 12k", "Angebot an Frau Berger schicken", "Termin klären?", "Rückruf", "Mail"])
        #expect(UserNotes.lines(of: " \n \n").isEmpty)
        // A dash inside a line or a number without a marker stays.
        #expect(UserNotes.lines(of: "2026 – ein gutes Jahr") == ["2026 – ein gutes Jahr"])
    }

    @Test("A note from the recording carries its moment; the statement is the text after it")
    func timedEntries() {
        let notes = "[00:05] Budget klären\n[1:02:03] Angebot schicken\n- [12:30] Mit Marker\nOhne Zeit\n[kein Zeitstempel] bleibt"
        #expect(UserNotes.entries(of: notes) == [
            UserNotes.Entry(time: 5, text: "Budget klären"),
            UserNotes.Entry(time: 3723, text: "Angebot schicken"),
            UserNotes.Entry(time: 750, text: "Mit Marker"),
            UserNotes.Entry(time: nil, text: "Ohne Zeit"),
            UserNotes.Entry(time: nil, text: "[kein Zeitstempel] bleibt"),
        ])
        #expect(UserNotes.lines(of: notes) == ["Budget klären", "Angebot schicken", "Mit Marker", "Ohne Zeit", "[kein Zeitstempel] bleibt"])
        // A time alone is no note.
        #expect(UserNotes.entries(of: "[00:05]   ").isEmpty)
    }

    @Test("Entries are stored one per line and read back unchanged")
    func roundTrip() {
        let entries = [
            UserNotes.Entry(time: 65, text: "Erste\nZeile"),
            UserNotes.Entry(time: nil, text: "Ohne Zeit"),
            UserNotes.Entry(time: 4000, text: "  "),
        ]
        let text = UserNotes.text(of: entries)
        #expect(text == "[01:05] Erste Zeile\nOhne Zeit")
        #expect(UserNotes.entries(of: text) == [UserNotes.Entry(time: 65, text: "Erste Zeile"), UserNotes.Entry(time: nil, text: "Ohne Zeit")])
    }
}

// MARK: - Storage

@Suite("User notes: storage")
@MainActor
struct UserNotesStorageTests {
    @Test("A note added afterwards carries the day and time it was added, to the minute")
    func laterEntries() throws {
        let added = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 14, minute: 30, second: 41)))
        let stored = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 14, minute: 30)))
        let notes = UserNotes.appending(UserNotes.Entry(addedAt: added, text: "Rückruf\nvereinbart"), to: "- [00:05] Budget klären\n")
        #expect(notes == "- [00:05] Budget klären\n[+2026-12-05 14:30] Rückruf vereinbart")
        #expect(UserNotes.entries(of: notes) == [
            UserNotes.Entry(time: 5, text: "Budget klären"),
            UserNotes.Entry(addedAt: stored, text: "Rückruf vereinbart"),
        ])
        #expect(UserNotes.lines(of: notes) == ["Budget klären", "Rückruf vereinbart"])
        #expect(UserNotes.entries(of: "[+2026-12-05] Ohne Uhrzeit").first?.isAddedLater == true)
        #expect(UserNotes.entries(of: "[+gestern] bleibt Text").first == UserNotes.Entry(text: "[+gestern] bleibt Text"))
        #expect(UserNotes.appending(UserNotes.Entry(addedAt: added, text: "  "), to: "Alt") == "Alt")
    }

    @Test("One note is changed or removed; the other lines stay as the user wrote them")
    func editOneEntry() throws {
        let notes = "- Erste\n[01:00] Zweite\n[+2026-12-05 14:30] Dritte"
        let entries = UserNotes.entries(of: notes)
        #expect(UserNotes.removing(entries[1], from: notes) == "- Erste\n[+2026-12-05 14:30] Dritte")
        var changed = entries[2]
        changed.text = "Dritte, ergänzt"
        #expect(UserNotes.replacing(entries[2], with: changed, in: notes) == "- Erste\n[01:00] Zweite\n[+2026-12-05 14:30] Dritte, ergänzt")
        changed.text = " "
        #expect(UserNotes.replacing(entries[2], with: changed, in: notes) == "- Erste\n[01:00] Zweite")
        #expect(UserNotes.removing(UserNotes.Entry(text: "Fehlt"), from: notes) == notes)
    }

    @Test("Notes are stored without surrounding blank space; a change counts as a content change")
    func setUserNotes() throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let note = Note(title: "Weekly", isTitleUserDefined: true, kind: .recording, status: .ready)
        try store.insert(note)
        #expect(!note.hasUserNotes)
        #expect(note.userNotes.isEmpty)

        let revision = note.contentRevision
        #expect(note.setUserNotes("  Budget klären\n\n"))
        #expect(note.userNotes == "Budget klären")
        #expect(note.hasUserNotes)
        #expect(note.contentRevision == revision + 1)

        // The same text again changes nothing.
        #expect(!note.setUserNotes("Budget klären  "))
        #expect(note.contentRevision == revision + 1)

        // While recording, typing is not yet a content change for the search index.
        #expect(note.setUserNotes("Budget klären\nAngebot", countsAsContentChange: false))
        #expect(note.contentRevision == revision + 1)

        #expect(note.setUserNotes(" "))
        #expect(!note.hasUserNotes)
    }

    @Test("The library edits the notes of a finished note and refuses those of a running recording")
    func library() throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let settings = makeIsolatedSettings()
        let processing = ProcessingCoordinator(
            store: store,
            settings: settings,
            transcription: TranscriptionService(
                appleSpeech: MockTranscriptionEngine(kind: .appleSpeech),
                whisper: MockTranscriptionEngine(kind: .appleSpeech),
                parakeet: MockTranscriptionEngine(kind: .appleSpeech)
            ),
            summarization: SummarizationService(languageModel: MockSummarizer(), fallback: MockSummarizer(), availability: { _ in .available }),
            diarizer: SpeakerDiarizer()
        )
        let library = NoteLibrary(store: store, processing: processing)
        let finished = Note(title: "Fertig", isTitleUserDefined: true, kind: .recording, status: .ready)
        let running = Note(title: "Läuft", isTitleUserDefined: true, kind: .recording, status: .recording)
        try store.insert(finished)
        try store.insert(running)

        #expect(library.setUserNotes("Rückruf bis Freitag", for: finished))
        #expect(finished.userNotes == "Rückruf bis Freitag")
        #expect(library.setUserNotes("", for: finished))
        #expect(!finished.hasUserNotes)

        #expect(!library.setUserNotes("Zu früh", for: running))
        #expect(!running.hasUserNotes)

        // Notes added afterwards, one at a time.
        #expect(library.setUserNotes("[00:10] Während der Aufnahme", for: finished))
        #expect(library.addUserNote("Später eingefallen", to: finished))
        #expect(!library.addUserNote("   ", to: finished))
        #expect(!library.addUserNote("Zu früh", to: running))
        let entries = UserNotes.entries(of: finished.userNotes)
        #expect(entries.map(\.text) == ["Während der Aufnahme", "Später eingefallen"])
        #expect(entries.map(\.isAddedLater) == [false, true])
        #expect(library.updateUserNote(entries[1], text: "Später, korrigiert", in: finished))
        #expect(UserNotes.lines(of: finished.userNotes) == ["Während der Aufnahme", "Später, korrigiert"])
        #expect(library.removeUserNote(UserNotes.entries(of: finished.userNotes)[0], from: finished))
        #expect(UserNotes.entries(of: finished.userNotes).map(\.isAddedLater) == [true])
    }

    @Test("V7 → V8 keeps every note and gives it empty notes")
    func migration() throws {
        let locations = try StorageLocations.temporary()
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: NotifyAISchemaV7.self)
            let configuration = ModelConfiguration(schema: schema, url: locations.databaseURL, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: configuration)
            let context = ModelContext(container)
            let note = NotifyAISchemaV7.Note(id: id, title: "Budget", isTitleUserDefined: true, kind: .recording, status: .ready,
                                             participants: ["Anna"], bodyText: "Das Budget liegt bei 12.000 Euro.")
            note.labels = ["Samsung"]
            context.insert(note)
            try context.save()
        }

        do {
            let store = try NoteStore(locations: locations)
            let note = try #require(store.note(id: id))
            #expect(note.title == "Budget")
            #expect(note.labels == ["Samsung"])
            #expect(note.bodyText == "Das Budget liegt bei 12.000 Euro.")
            #expect(note.userNotes.isEmpty)
            #expect(note.setUserNotes("Neu"))
            #expect(store.saveReportingErrors())
        }
        // The store must outlive the note it hands out.
        let reopened = try NoteStore(locations: locations)
        #expect(reopened.note(id: id)?.userNotes == "Neu")
    }
}

// MARK: - Summary

@Suite("User notes: summary")
struct UserNotesSummaryTests {
    private let transcript = "Der Kunde wünscht einen Relaunch der Website. Das Budget liegt bei 18.000 Euro. Wer die Website später pflegt, ist offen."

    private func request(notes: String) -> SummaryRequest {
        SummaryRequest(text: transcript, language: .german, focus: .sales, kind: .recording, markedPassages: [], userNotes: notes)
    }

    private func service(_ responder: TemplateResponder) -> SummarizationService {
        SummarizationService(
            languageModel: FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens),
            fallback: ExtractiveSummarizer(),
            availability: { _ in .available }
        )
    }

    @Test("The model receives the notes with the text and is told to reflect them")
    func promptContainsNotes() async throws {
        let responder = ScriptedResponder { _, _ in Scripted.summary }
        let summarizer = FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens)
        _ = try await summarizer.summarize(request(notes: "Angebot an Frau Berger schicken\nBudget ist knapp")) { _ in }

        let prompt = try #require(responder.recorded.last?.prompt)
        #expect(prompt.contains("Text:\n\n\(transcript)"))
        #expect(prompt.contains("The user wrote these notes themselves"))
        #expect(prompt.contains("- Angebot an Frau Berger schicken"))
        #expect(prompt.contains("- Budget ist knapp"))
        // The moments notes were written at mean nothing to the model; only their text goes.
        let timed = ScriptedResponder { _, _ in Scripted.summary }
        _ = try await FoundationModelSummarizer(responder: timed, measure: TextChunker.estimatedTokens)
            .summarize(request(notes: "[03:10] Angebot an Frau Berger schicken")) { _ in }
        let timedPrompt = try #require(timed.recorded.last?.prompt)
        #expect(timedPrompt.contains("- Angebot an Frau Berger schicken"))
        #expect(!timedPrompt.contains("[03:10]"))
        // The notes follow the text.
        let text = try #require(prompt.range(of: transcript))
        let notes = try #require(prompt.range(of: "Angebot an Frau Berger"))
        #expect(text.upperBound <= notes.lowerBound)
        let instructions = FoundationModelSummarizer.instructions(for: request(notes: "x"), task: .summary)
        #expect(instructions.contains("notes of their own"))
    }

    @Test("Notes added afterwards reach the model marked as additions, not as something said")
    func promptMarksLaterNotes() async throws {
        let responder = ScriptedResponder { _, _ in Scripted.summary }
        let summarizer = FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens)
        _ = try await summarizer.summarize(request(notes: "[01:00] Budget ist knapp\n[+2026-12-05 14:30] Rückruf am Montag vereinbart")) { _ in }
        let prompt = try #require(responder.recorded.last?.prompt)
        #expect(prompt.contains("- Budget ist knapp"))
        #expect(prompt.contains("- (added afterwards) Rückruf am Montag vereinbart"))
        #expect(prompt.contains("were written after the conversation"))
        #expect(!prompt.contains("2026-12-05"))

        let plain = ScriptedResponder { _, _ in Scripted.summary }
        _ = try await FoundationModelSummarizer(responder: plain, measure: TextChunker.estimatedTokens)
            .summarize(request(notes: "Budget ist knapp")) { _ in }
        #expect(try #require(plain.recorded.last?.prompt).contains("after the conversation") == false)
    }

    @Test("Without notes the request stays as it was")
    func promptWithoutNotes() async throws {
        let responder = ScriptedResponder { _, _ in Scripted.summary }
        let summarizer = FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens)
        _ = try await summarizer.summarize(request(notes: " \n")) { _ in }
        let prompt = try #require(responder.recorded.last?.prompt)
        #expect(!prompt.contains("The user wrote these notes"))
        #expect(!FoundationModelSummarizer.instructions(for: request(notes: ""), task: .summary).contains("notes of their own"))
    }

    @Test("Notes that do not fit are cut line by line and the summary says so")
    func notesAreLimited() async throws {
        let responder = ScriptedResponder { _, _ in Scripted.summary }
        let summarizer = FoundationModelSummarizer(responder: responder, measure: TextChunker.estimatedTokens)
        let lines = (1...300).map { "Notiz Nummer \($0) mit etwas Inhalt, damit sie Platz braucht." }
        let summary = try await summarizer.summarize(request(notes: lines.joined(separator: "\n"))) { _ in }

        let prompt = try #require(responder.recorded.last?.prompt)
        #expect(prompt.contains("- Notiz Nummer 1 mit"))
        #expect(!prompt.contains("Notiz Nummer 300 mit"))
        #expect(await TextChunker.estimatedTokens(prompt) <= LanguageModelEngine.appleIntelligence.inputTokenBudget + 400)
        #expect(summary.processingNotes.contains { $0.contains("Zeilen deiner Notizen") })
    }

    @Test("The template's own headings are filled from the notes as well")
    func templateHeadings() async throws {
        let responder = TemplateResponder(sections: [["Rückruf bis Freitag"]])
        let template = TemplateGuidance(name: "Vertrieb", instructions: "", headings: ["Einwände"])
        var request = request(notes: "Rückruf bis Freitag")
        request.template = template
        let summary = try await service(responder).summarize(request) { _ in }
        #expect(summary.templateSections.first?.points == ["Rückruf bis Freitag"])
        #expect(responder.prompts.contains { $0.contains("- Rückruf bis Freitag") })
    }

    @Test("The extractive fallback puts the notes first and sorts decisions and questions among them")
    func extractive() async throws {
        let notes = "Beschlossen: Launch am 1. Oktober\nAnna übernimmt die Abstimmung mit der Agentur bis Freitag\nWer zahlt das Hosting?"
        let summary = try await ExtractiveSummarizer().summarize(request(notes: notes)) { _ in }
        #expect(summary.keyPoints.prefix(3).map { $0 } == notes.components(separatedBy: "\n"))
        #expect(summary.decisions.contains("Beschlossen: Launch am 1. Oktober"))
        #expect(summary.openQuestions.contains("Wer zahlt das Hosting?"))
    }

    @Test("Statements the notes support survive the fact check; without the notes they are dropped")
    func grounding() {
        let notes = "Die Agentur liefert die Motive erst im November."
        var generated = NoteSummary(overview: "Relaunch", source: .appleIntelligence)
        generated.keyPoints = ["Die Agentur liefert die Motive erst im November."]
        let withNotes = SummaryGrounding(text: transcript + "\n\n" + notes, languageCode: "de").apply(to: generated)
        let withoutNotes = SummaryGrounding(text: transcript, languageCode: "de").apply(to: generated)
        #expect(withNotes.keyPoints == generated.keyPoints)
        #expect(withoutNotes.keyPoints.isEmpty)
    }

}

// MARK: - Processing

@Suite("User notes: processing")
@MainActor
struct UserNotesProcessingTests {
    @Test("The note's notes reach the summarizer, and what they support is part of the summary")
    func pipeline() async throws {
        let store = try NoteStore(locations: try StorageLocations.temporary(), inMemory: true)
        let note = Note(title: "Weekly", isTitleUserDefined: true, kind: .recording, status: .queued)
        let segments = Fixture.segments(["Wir sprechen über die Website."])
        note.setTranscript(encoded: try Transcript.encode(segments), plainText: Transcript.plainText(of: segments), engine: .appleSpeech)
        note.setUserNotes("Angebot an Frau Berger schicken")
        try store.insert(note)

        let input = SummaryInput(note: note, segments: segments)
        #expect(input.request.userNotes == "Angebot an Frau Berger schicken")
        #expect(input.groundingText.hasSuffix("Angebot an Frau Berger schicken"))
        #expect(input.groundingText.hasPrefix(input.request.text))

        let plain = Note(title: "Ohne", isTitleUserDefined: true, kind: .recording, status: .queued)
        let withoutNotes = SummaryInput(note: plain, segments: segments)
        #expect(withoutNotes.groundingText == withoutNotes.request.text)
    }
}

// MARK: - Export

@Suite("User notes: export")
struct UserNotesExportTests {
    private func snapshot(notes: String) -> MarkdownExporter.NoteSnapshot {
        MarkdownExporter.NoteSnapshot(
            title: "Sprint Review",
            createdAt: Date(timeIntervalSince1970: 1_790_000_000),
            duration: 125,
            participants: [],
            summary: NoteSummary(overview: "Das Team hat den Sprint abgeschlossen.", source: .appleIntelligence),
            markers: [],
            segments: [],
            bodyText: "",
            userNotes: notes
        )
    }

    @Test("The notes are a section of their own, after the summary, as a list")
    func section() {
        let markdown = MarkdownExporter().markdown(for: snapshot(notes: "- Release am Montag\nMail an Ben"))
        #expect(markdown.contains("## Eigene Notizen\n\n- Release am Montag\n- Mail an Ben"))
        let overview = markdown.range(of: "## Überblick")
        let notes = markdown.range(of: "## Eigene Notizen")
        #expect(overview != nil && notes != nil && overview!.lowerBound < notes!.lowerBound)
    }

    @Test("Notes from the recording keep their moment in the export")
    func timedSection() {
        let markdown = MarkdownExporter().markdown(for: snapshot(notes: "[02:05] Release am Montag\nMail an Ben"))
        #expect(markdown.contains("## Eigene Notizen\n\n- 02:05 – Release am Montag\n- Mail an Ben"))
    }

    @Test("Notes added afterwards are marked in the export")
    func laterSection() throws {
        let markdown = MarkdownExporter().markdown(for: snapshot(notes: "[02:05] Release am Montag\n[+2026-12-05 14:30] Mail an Ben"))
        let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 5)))
            .formatted(date: .abbreviated, time: .omitted)
        #expect(markdown.contains("- 02:05 – Release am Montag\n- Nachträglich (\(day)): Mail an Ben"))
    }

    @Test("Without notes the export is unchanged; redaction covers the notes")
    func absentAndRedacted() {
        #expect(!MarkdownExporter().markdown(for: snapshot(notes: "")).contains("Eigene Notizen"))
        let redacted = MarkdownExporter().markdown(for: snapshot(notes: "Mail an ben@example.com"), options: .init(redactsPersonalData: true))
        #expect(!redacted.contains("ben@example.com"))
    }
}

// MARK: - Search

@Suite("User notes: search")
struct UserNotesSearchTests {
    @Test("A note is found by a word that only its notes contain")
    func found() {
        let notes = "Rückruf bei Frau Hofmann wegen der Lieferverzögerung"
        let note = IndexableNote(
            title: "Weekly",
            bodyText: "",
            segments: Fixture.segments(["Wir sprechen über das Budget der Herbstkampagne."]),
            summary: NoteSummary(overview: "Budget.", source: .appleIntelligence),
            userNotes: notes
        )
        let entry = KnowledgeIndexBuilder(embedder: SentenceEmbedder()).entry(for: note)
        #expect(entry.passages.contains { $0.kind == .summary && $0.text.contains("Lieferverzögerung") })

        let retriever = HybridRetriever(index: Fixture.index([note, Fixture.lecture]), embedder: SentenceEmbedder())
        let result = retriever.search(SearchRequest(text: "Lieferverzögerung Hofmann", languageCode: "de"))
        #expect(result.notes.first?.note.title == "Weekly")
    }
}
