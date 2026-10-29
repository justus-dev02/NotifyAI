//
//  IndexedPassage.swift
//  NotifyAIKnowledge
//

import Foundation

/// A searchable piece of a note: a few transcript segments, a paragraph of a document or
/// the note's summary.
struct IndexedPassage: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case transcript
        case text
        case summary
    }

    let id: String
    let noteID: UUID
    let kind: Kind
    /// In memory or on disk (`PassageText`); reading it from disk costs a file access.
    private(set) var content: PassageText
    /// Position in the recording, for jumping to the passage.
    let start: TimeInterval?
    /// Search term frequencies (see `TextAnalysis.terms`), as positions in the note's `terms`.
    var termFrequencies = PassageTerms()
    let termCount: Int

    var text: String { content.string }

    init(
        id: String,
        noteID: UUID,
        kind: Kind,
        text: String,
        start: TimeInterval?,
        termFrequencies: PassageTerms = PassageTerms(),
        termCount: Int
    ) {
        self.id = id
        self.noteID = noteID
        self.kind = kind
        content = PassageText(text)
        self.start = start
        self.termFrequencies = termFrequencies
        self.termCount = termCount
    }

    private enum CodingKeys: String, CodingKey {
        case id, noteID, kind, text, start, termFrequencies, termCount
    }

    /// Without its text when the store keeps the texts in a file of their own; it attaches
    /// them after loading (`IndexedNote.attachPassageTexts(_:)`).
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        noteID = try container.decode(UUID.self, forKey: .noteID)
        kind = try container.decode(Kind.self, forKey: .kind)
        content = PassageText(try container.decodeIfPresent(String.self, forKey: .text) ?? "")
        start = try container.decodeIfPresent(TimeInterval.self, forKey: .start)
        termFrequencies = try container.decode(PassageTerms.self, forKey: .termFrequencies)
        termCount = try container.decode(Int.self, forKey: .termCount)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(noteID, forKey: .noteID)
        try container.encode(kind, forKey: .kind)
        if encoder.userInfo[.passageTextsStoredSeparately] as? Bool != true {
            try container.encode(text, forKey: .text)
        }
        try container.encodeIfPresent(start, forKey: .start)
        try container.encode(termFrequencies, forKey: .termFrequencies)
        try container.encode(termCount, forKey: .termCount)
    }

    mutating func attach(_ file: PassageTextFile, index: Int) {
        content = PassageText(file: file, index: index)
    }
}

/// The text of a search passage.
///
/// While a note is indexed, its texts are in memory. A loaded index keeps them on disk, one
/// file per note (`PassageTextFile`), and reads a text only when it is shown or answered
/// from: ranking needs only terms and vectors, and the texts were a third of the index's
/// memory (docs/Performance.md).
struct PassageText: Hashable, Sendable {
    private enum Storage: Hashable, Sendable {
        case inline(String)
        case stored(PassageTextFile, index: Int)
    }

    private let storage: Storage

    init(_ text: String) {
        storage = .inline(text)
    }

    init(file: PassageTextFile, index: Int) {
        storage = .stored(file, index: index)
    }

    /// The text; empty if the file has been replaced by a newer version of the note since.
    var string: String {
        switch storage {
        case .inline(let text): text
        case .stored(let file, let index): file.text(at: index) ?? ""
        }
    }
}

/// The passage texts of one note on disk: a count, the byte offsets of every text and the
/// texts in UTF-8, one after another. Only the offsets are kept in memory.
final class PassageTextFile: Hashable, Sendable {
    let url: URL
    /// `count + 1` offsets into the texts; text `i` spans `offsets[i]..<offsets[i + 1]`.
    private let offsets: [UInt32]

    private static let wordSize = MemoryLayout<UInt32>.size

    var count: Int { max(0, offsets.count - 1) }

    private init(url: URL, offsets: [UInt32]) {
        self.url = url
        self.offsets = offsets
    }

    /// The file's layout for `texts`.
    static func encode(_ texts: [String]) -> Data {
        var offsets: [UInt32] = [0]
        var body = Data()
        for text in texts {
            body.append(contentsOf: Data(text.utf8))
            offsets.append(UInt32(clamping: body.count))
        }
        var data = Data()
        withUnsafeBytes(of: UInt32(texts.count).littleEndian) { data.append(contentsOf: $0) }
        for offset in offsets {
            withUnsafeBytes(of: offset.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(body)
        return data
    }

    /// Reads only the header of the file at `url`; `nil` if it is missing or damaged.
    static func open(_ url: URL) -> PassageTextFile? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let countData = try? handle.read(upToCount: wordSize), countData.count == wordSize else { return nil }
        let count = Int(countData.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
        let headerBytes = (count + 1) * wordSize
        guard let header = try? handle.read(upToCount: headerBytes), header.count == headerBytes else { return nil }
        let offsets = (0...count).map { index in
            header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: index * wordSize, as: UInt32.self)) }
        }
        guard zip(offsets, offsets.dropFirst()).allSatisfy({ $0 <= $1 }) else { return nil }
        return PassageTextFile(url: url, offsets: offsets)
    }

    func text(at index: Int) -> String? {
        guard index >= 0, index < count, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let start = UInt64((offsets.count + 1) * Self.wordSize) + UInt64(offsets[index])
        let length = Int(offsets[index + 1] - offsets[index])
        guard length > 0 else { return "" }
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.read(upToCount: length), data.count == length
        else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

    static func == (lhs: PassageTextFile, rhs: PassageTextFile) -> Bool {
        lhs === rhs
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

extension CodingUserInfoKey {
    // Set by `KnowledgeIndexStore`: passages are encoded without their text, which goes into
    // the note's `PassageTextFile`.
    // swiftlint:disable:next force_unwrapping
    static let passageTextsStoredSeparately = CodingUserInfoKey(rawValue: "passageTextsStoredSeparately")!
}
