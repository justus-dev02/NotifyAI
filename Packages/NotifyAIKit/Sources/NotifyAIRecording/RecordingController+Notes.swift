//
//  RecordingController+Notes.swift
//  NotifyAIRecording
//

import Foundation
import NotifyAICore

/// The notes the user writes during the recording.
extension RecordingController {
    /// Adds the note being typed, with the moment it was begun. Its place in the live
    /// transcript is after the text that was final when it was added.
    public func addLiveNote() {
        let text = noteDraft.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard canEditNotes, !text.isEmpty else { return }
        let note = LiveNote(time: noteDraftTime ?? recorder.recordedTime, text: text, anchor: transcript.segments.count)
        noteDraft = ""
        liveNoteEntries.append(note)
    }

    /// Changes the text of a note; an empty text removes it.
    public func updateLiveNote(id: LiveNote.ID, text: String) {
        guard canEditNotes, let index = liveNoteEntries.firstIndex(where: { $0.id == id }) else { return }
        let text = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            liveNoteEntries.remove(at: index)
        } else {
            liveNoteEntries[index].text = text
        }
    }

    public func removeLiveNote(id: LiveNote.ID) {
        guard canEditNotes else { return }
        liveNoteEntries.removeAll { $0.id == id }
    }

    // MARK: - Saving

    /// Saves the notes a moment after the last change: typing does not write to the database
    /// on every key.
    func scheduleNotesSave() {
        guard noteID != nil else { return }
        notesSave?.cancel()
        notesSave = Task { [weak self] in
            try? await Task.sleep(for: Self.notesSaveDelay)
            guard !Task.isCancelled else { return }
            self?.saveNotes()
        }
    }

    /// Writes `liveNotes`, including the note being typed, into the note of the running
    /// recording. The change is not yet a content change for the search index; stopping the
    /// recording counts it.
    private func saveNotes() {
        guard let noteID, let note = store.note(id: noteID) else { return }
        if note.setUserNotes(liveNotes, countsAsContentChange: false) {
            store.saveReportingErrors()
        }
    }
}
