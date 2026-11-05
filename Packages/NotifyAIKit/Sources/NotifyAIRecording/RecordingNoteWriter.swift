//
//  RecordingNoteWriter.swift
//  NotifyAIRecording
//

import AudioCapture
import Foundation
import NotifyAIAudio
import NotifyAICore
import NotifyAIPersistence
import NotifyAISupport
import NotifyAITranscription

/// Creates the note of a new recording and completes it when the recording stops.
@MainActor
struct RecordingNoteWriter {
    let store: NoteStore

    /// What the user added to the recording while it ran.
    struct Annotations {
        /// Moments flagged as important.
        let markers: [Marker]
        /// The notes the user wrote.
        let notes: String
    }

    /// The note as it is stored while recording: title, context and consent.
    func makeNote(draft: RecordingController.Draft, configuration: CaptureConfiguration, language: TranscriptionLanguage) -> Note {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let participants = draft.participants
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let id = UUID()
        let note = Note(
            id: id,
            title: title.isEmpty ? AutomaticTitle.make(for: .recording) : title,
            isTitleUserDefined: !title.isEmpty,
            kind: .recording,
            status: .recording,
            focus: draft.focus,
            language: language,
            participants: participants,
            consentConfirmedAt: .now,
            audioFileName: NoteStore.recordingFileName(for: id)
        )
        note.summaryTemplateID = draft.templateID
        note.setLabels(draft.labels.split(separator: ",").map(String.init))
        note.audioSource = configuration.source
        if configuration.source.usesSystemAudio, case .app(_, let name) = configuration.systemAudioTarget {
            note.sourceAppName = name
        }
        return note
    }

    /// Stores duration, markers, the user's notes, source levels and the live transcript, and gives a recording
    /// without a user title a title from its keywords right away (the summary refines it).
    func complete(
        noteID: UUID,
        result: RecordingResult,
        annotations: Annotations,
        transcript liveTranscript: [TranscriptSegment],
        engine: TranscriptionEngineKind
    ) async {
        guard let note = store.note(id: noteID) else { return }
        // The live transcript is checked against the finished file like a file transcript:
        // text without speech in the audio (silence, background noise) is dropped. If nothing
        // remains, the processing transcribes the file and reports a recording without speech.
        let audioURL = store.audioURL(for: note)
        let transcript = if let audioURL {
            (try? await TranscriptVerifier().verify(liveTranscript, audioAt: audioURL)) ?? liveTranscript
        } else {
            liveTranscript
        }
        guard let note = store.note(id: noteID) else { return }
        let needsTitle = !note.isTitleUserDefined && !transcript.isEmpty
        let languageCode = note.language.languageCode
        let createdAt = note.createdAt
        let text = transcript.map(\.text).joined(separator: " ")
        let (encoded, plainText, keywords) = await Self.prepare(
            transcript,
            titleKeywordsFrom: needsTitle ? text : nil,
            languageCode: languageCode
        )

        // The note may have been deleted while the keywords were computed.
        guard let note = store.note(id: noteID) else { return }
        note.duration = result.duration
        note.markers = annotations.markers
        note.setUserNotes(annotations.notes)
        note.sourceActivity = result.sourceActivity
        note.status = .queued
        if !transcript.isEmpty, let encoded {
            note.setTranscript(encoded: encoded, plainText: plainText, engine: engine)
        }
        if !keywords.isEmpty {
            note.title = AutomaticTitle.make(keywords: keywords, date: createdAt)
        }
        store.saveReportingErrors()
    }

    /// Encodes the transcript and finds title keywords, off the main actor.
    @concurrent
    private static func prepare(
        _ transcript: [TranscriptSegment],
        titleKeywordsFrom text: String?,
        languageCode: String
    ) async -> (encoded: Data?, plainText: String, keywords: [String]) {
        (
            try? Transcript.encode(transcript),
            Transcript.plainText(of: transcript),
            text.map { TextAnalysis.keywords(in: $0, languageCode: languageCode, limit: 2) } ?? []
        )
    }
}
