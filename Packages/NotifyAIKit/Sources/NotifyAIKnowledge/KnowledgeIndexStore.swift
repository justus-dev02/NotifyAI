//
//  KnowledgeIndexStore.swift
//  NotifyAIKnowledge
//

import Foundation
import NotifyAICore
import NotifyAISupport
import OSLog

/// Where the search index is kept. Implemented by `KnowledgeIndexStore`; tests can record
/// what is written.
package protocol KnowledgeIndexPersisting: Sendable {
    /// All stored notes, or an empty index when the stored format is outdated.
    func load() async -> KnowledgeIndex
    func save(_ note: IndexedNote) async
    func remove(_ noteIDs: [UUID]) async
    func removeAll() async
}

/// Stores the search index on disk, two files per note: the entry, and its passage texts
/// (`PassageTextFile`), which a loaded index reads only for the passages it shows.
///
/// Indexing a note writes only that note's file (a few KB to a few hundred KB) instead of
/// the whole index, so the cost of an update does not grow with the number of notes.
/// A manifest records the format version; an index in an older format is discarded and
/// rebuilt. Files are loaded in parallel at launch.
package actor KnowledgeIndexStore: KnowledgeIndexPersisting {
    private struct Manifest: Codable {
        var formatVersion: Int
    }

    private let directory: URL
    /// The single-file index of earlier versions, removed on first launch.
    private let legacyFile: URL?
    private let logger = Logger.processing
    private let encoder: PropertyListEncoder = {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        encoder.userInfo[.passageTextsStoredSeparately] = true
        return encoder
    }()

    package init(directory: URL, legacyFile: URL? = nil) {
        self.directory = directory
        self.legacyFile = legacyFile
    }

    /// All stored notes, or an empty index when the stored format is outdated.
    package func load() async -> KnowledgeIndex {
        if let legacyFile {
            try? FileManager.default.removeItem(at: legacyFile)
        }
        guard let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? PropertyListDecoder().decode(Manifest.self, from: manifestData),
              manifest.formatVersion == KnowledgeIndex.formatVersion
        else {
            removeAll()
            return KnowledgeIndex()
        }

        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let noteFiles = files.filter { $0.pathExtension == "plist" && $0 != manifestURL }
        let directory = directory
        let notes = await withTaskGroup(of: IndexedNote?.self) { group in
            for file in noteFiles {
                group.addTask {
                    guard let data = try? Data(contentsOf: file),
                          var note = try? PropertyListDecoder().decode(IndexedNote.self, from: data),
                          let texts = PassageTextFile.open(Self.textsURL(for: note, in: directory)),
                          // Without its texts the entry is useless: the note is indexed again.
                          note.attachPassageTexts(texts)
                    else { return nil }
                    return note
                }
            }
            var notes: [UUID: IndexedNote] = [:]
            for await note in group {
                if let note { notes[note.id] = note }
            }
            return notes
        }
        return KnowledgeIndex(notes: notes)
    }

    package func save(_ note: IndexedNote) {
        do {
            try ensureManifest()
            // The texts first and under a new name: a loaded index may still read the old
            // file, and the entry must never point to texts that are not there.
            let texts = Self.textsURL(for: note, in: directory)
            try write(PassageTextFile.encode(note.passages.map(\.text)), to: texts)
            try write(try encoder.encode(note), to: fileURL(for: note.id))
            removeTexts(of: note.id, except: texts)
        } catch {
            logger.error("Saving an index entry failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    package func remove(_ noteIDs: [UUID]) {
        for id in noteIDs {
            try? FileManager.default.removeItem(at: fileURL(for: id))
            removeTexts(of: id, except: nil)
        }
    }

    package func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Private

    private var manifestURL: URL {
        directory.appending(path: "manifest.plist", directoryHint: .notDirectory)
    }

    private func fileURL(for noteID: UUID) -> URL {
        directory.appending(path: "\(noteID.uuidString).plist", directoryHint: .notDirectory)
    }

    /// Named after the indexed content, so a new version of a note never overwrites the
    /// texts an earlier snapshot of the index still reads.
    private static func textsURL(for note: IndexedNote, in directory: URL) -> URL {
        directory.appending(path: "\(note.id.uuidString)-\(note.contentHash.prefix(16)).texts", directoryHint: .notDirectory)
    }

    private func removeTexts(of noteID: UUID, except kept: URL?) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "texts" && file.lastPathComponent.hasPrefix(noteID.uuidString)
            && file.lastPathComponent != kept?.lastPathComponent {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func ensureManifest() throws {
        guard !FileManager.default.fileExists(atPath: manifestURL.path(percentEncoded: false)) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(try encoder.encode(Manifest(formatVersion: KnowledgeIndex.formatVersion)), to: manifestURL)
    }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        // Contains transcript text: protected like the recordings.
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}
