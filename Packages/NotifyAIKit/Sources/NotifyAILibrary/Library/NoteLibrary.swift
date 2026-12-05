//
//  NoteLibrary.swift
//  NotifyAILibrary
//

import Foundation
import NotifyAICore
import NotifyAIPersistence
import NotifyAIProcessing
import NotifyAISupport
import Observation
import SwiftData

/// The changes a user makes to notes: favorites, titles, markers, deleting notes or
/// only their recording or transcript.
///
/// This is the app's only way to change a note. Models are read-only outside this package
/// (`public package(set)`), so a view cannot write a model and forget to save, and every
/// change reaches the listeners of `NoteStore.events` (search index, task board). Failures
/// are reported through those events too; the app shows them as notices.
@MainActor
@Observable
public final class NoteLibrary {
    @ObservationIgnored private let store: NoteStore
    @ObservationIgnored private let processing: ProcessingCoordinator

    package init(store: NoteStore, processing: ProcessingCoordinator) {
        self.store = store
        self.processing = processing
    }

    public func setFavorite(_ isFavorite: Bool, for note: Note) {
        guard note.isFavorite != isFavorite else { return }
        note.isFavorite = isFavorite
        store.saveReportingErrors()
    }

    /// Gives the note a title of the user's choice; automatic titles no longer replace it.
    /// - Returns: `false` for an empty title, which is ignored.
    @discardableResult
    public func rename(_ note: Note, to title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        note.title = trimmed
        note.isTitleUserDefined = true
        store.saveReportingErrors()
        return true
    }

    /// Adds a marker, e.g. at the playback position. A marker at the same moment as an
    /// existing one is ignored.
    public func addMarker(_ marker: Marker, to note: Note) {
        let markers = note.markers.adding(marker)
        guard markers.count != note.markers.count else { return }
        note.markers = markers
        store.saveReportingErrors()
    }

    // MARK: Notes of the user's own

    /// Replaces the notes the user wrote to the note, e.g. to correct them afterwards. An
    /// empty text removes them. The summary takes the change into account the next time it
    /// is made. The notes of a recording that is still running belong to the recording.
    /// - Returns: `false` for a note that is being recorded or when saving failed.
    @discardableResult
    public func setUserNotes(_ text: String, for note: Note) -> Bool {
        guard note.status != .recording else { return false }
        guard note.setUserNotes(text) else { return true }
        return store.saveReportingErrors()
    }

    /// Adds a note to a finished note, marked with the day and time it was added, so it stays
    /// apart from what was said and from the notes written while recording. The lines before
    /// stay as the user wrote them.
    /// - Returns: `false` for an empty text, a note that is being recorded or when saving failed.
    @discardableResult
    public func addUserNote(_ text: String, to note: Note, at date: Date = .now) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let entry = UserNotes.Entry(addedAt: date, text: text)
        return setUserNotes(UserNotes.appending(entry, to: note.userNotes), for: note)
    }

    /// Changes the text of one of the notes; it keeps its time and its day. An empty text
    /// removes it.
    @discardableResult
    public func updateUserNote(_ entry: UserNotes.Entry, text: String, in note: Note) -> Bool {
        var changed = entry
        changed.text = text
        return setUserNotes(UserNotes.replacing(entry, with: changed, in: note.userNotes), for: note)
    }

    /// Removes one of the notes.
    @discardableResult
    public func removeUserNote(_ entry: UserNotes.Entry, from note: Note) -> Bool {
        setUserNotes(UserNotes.removing(entry, from: note.userNotes), for: note)
    }

    // MARK: Deleting

    /// Whether the note's audio can be deleted now: it has an audio file and is neither being
    /// recorded nor processed (transcription and speaker detection read the file).
    public func canDeleteAudio(of note: Note) -> Bool {
        note.hasAudioFile && note.status != .recording && !note.status.isProcessing
    }

    /// Deletes only the recordings of the notes, to free space. Transcript, summary
    /// and speakers stay; the notes can no longer be played or transcribed again. Notes whose
    /// audio cannot be deleted now (see `canDeleteAudio`) are left out.
    /// - Returns: Whether the change was saved.
    @discardableResult
    public func deleteAudio(of notes: [Note]) -> Bool {
        let deletable = notes.filter(canDeleteAudio)
        guard !deletable.isEmpty else { return true }
        do {
            try store.removeAudio(of: deletable)
            return true
        } catch {
            store.events.send(.saveFailed(error))
            return false
        }
    }

    /// The notes whose recording can be deleted, newest first: all of them, or those recorded
    /// before `cutoff`. Favorites only when asked for.
    public func notesWithAudio(recordedBefore cutoff: Date? = nil, includingFavorites: Bool = true) -> [Note] {
        let latest = cutoff ?? .distantFuture
        let descriptor = FetchDescriptor<Note>(
            predicate: #Predicate { $0.audioFileName != nil && $0.createdAt < latest },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return store.fetch(descriptor).filter { canDeleteAudio(of: $0) && (includingFavorites || !$0.isFavorite) }
    }

    /// The space the recordings of the notes take, in bytes.
    public func audioSize(of notes: [Note]) async -> Int64 {
        let urls = notes.compactMap(store.audioURL(for:))
        return await Self.allocatedSize(of: urls)
    }

    /// Whether the transcript can be deleted now: the note has one and is not being processed.
    public func canDeleteTranscript(of note: Note) -> Bool {
        note.hasTranscript && note.status != .recording && !note.status.isProcessing
    }

    /// Deletes the transcript and its speakers. Summary, markers and the recording
    /// stay; with the recording the note can be transcribed again.
    /// - Returns: Whether the change was saved.
    @discardableResult
    public func deleteTranscript(of note: Note) -> Bool {
        guard canDeleteTranscript(of: note) else { return false }
        note.clearTranscript()
        return store.saveReportingErrors()
    }

    /// Stops processing the note and deletes it with its audio file.
    public func delete(_ note: Note) {
        processing.cancel(noteID: note.id)
        store.deleteReportingErrors(note)
    }

    /// Stops all processing and deletes every note.
    /// - Throws: When the deletion could not be written; nothing was deleted then.
    public func deleteAll() throws {
        processing.cancelAll()
        try store.deleteAll()
    }

    /// The audio file of a note, if it has one.
    public func audioURL(for note: Note) -> URL? {
        store.audioURL(for: note)
    }

    @concurrent
    private static func allocatedSize(of urls: [URL]) async -> Int64 {
        urls.reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
    }
}
