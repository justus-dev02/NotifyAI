//
//  LiveNote.swift
//  NotifyAIRecording
//

import Foundation
import NotifyAICore

/// A note the user wrote during the recording.
public struct LiveNote: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// Seconds into the recording when the user began writing it.
    public var time: TimeInterval
    public var text: String
    /// How many transcript segments were final when the note was added. The live transcript
    /// shows the note after them, so it stays where it appeared while the transcript grows.
    public let anchor: Int

    public init(id: UUID = UUID(), time: TimeInterval, text: String, anchor: Int) {
        self.id = id
        self.time = time
        self.text = text
        self.anchor = anchor
    }
}

/// The live transcript as the recording screen shows it: paragraphs of finalized text with the
/// user's notes between them, and the paragraph that is still being spoken.
///
/// Recognizers finalize short phrases, often a sentence or less. Shown one per line, the
/// transcript reads like a list; Apple's apps flow them into paragraphs instead, which start
/// after a noticeable pause. The paragraph that is still open grows with the next phrases and
/// carries the volatile text at its end, so words never jump from one line into another when
/// they become final.
public struct LiveTranscriptLayout: Equatable, Sendable {
    /// A pause at least this long between two phrases starts a new paragraph.
    static let paragraphPause: TimeInterval = 1.8
    /// A paragraph that reached this many characters ends at the next sentence end.
    static let paragraphLength = 420

    public enum Item: Identifiable, Equatable, Sendable {
        /// Finalized text that does not change any more; identified by its first segment.
        case paragraph(id: UUID, text: String)
        case note(LiveNote)

        public var id: UUID {
            switch self {
            case .paragraph(let id, _): id
            case .note(let note): note.id
            }
        }
    }

    /// Paragraphs and notes before the open paragraph, in order.
    public var items: [Item] = []
    /// Finalized text the next phrases continue; the volatile text follows it.
    public var openParagraph = ""
    /// Notes added after the last finalized text. They follow the open paragraph, and the
    /// volatile text, which is spoken after them, follows the notes.
    public var trailingNotes: [LiveNote] = []
    /// When the last finalized phrase ended.
    public var lastSegmentEnd: TimeInterval?

    /// Whether volatile text that began at `volatileStart` starts a paragraph of its own
    /// instead of continuing the open one: after a pause, or after notes. Deciding it before
    /// the text is final keeps the words where they are when they become final.
    public func volatileStartsParagraph(at volatileStart: TimeInterval?) -> Bool {
        guard !openParagraph.isEmpty, trailingNotes.isEmpty else { return true }
        guard let volatileStart, let lastSegmentEnd else { return false }
        return volatileStart - lastSegmentEnd >= Self.paragraphPause
    }

    public init(segments: some Collection<TranscriptSegment>, notes: [LiveNote], firstSegmentIndex: Int = 0) {
        var notes = notes.sorted { ($0.anchor, $0.time) < ($1.anchor, $1.time) }[...]
        var paragraphID: UUID?
        var paragraph = ""
        var previousEnd: TimeInterval?

        func closeParagraph() {
            if let paragraphID, !paragraph.isEmpty {
                items.append(.paragraph(id: paragraphID, text: paragraph))
            }
            paragraphID = nil
            paragraph = ""
        }

        for (offset, segment) in segments.enumerated() {
            let index = firstSegmentIndex + offset
            // Notes written before this segment was final come before it.
            while let note = notes.first, note.anchor <= index {
                closeParagraph()
                items.append(.note(note))
                notes.removeFirst()
            }
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let previousEnd, segment.start - previousEnd >= Self.paragraphPause {
                closeParagraph()
            } else if paragraph.count >= Self.paragraphLength, paragraph.last.map(Self.endsSentence) == true {
                closeParagraph()
            }
            if paragraphID == nil {
                paragraphID = segment.id
                paragraph = text
            } else {
                paragraph += " " + text
            }
            previousEnd = segment.end
        }
        openParagraph = paragraph
        trailingNotes = Array(notes)
        lastSegmentEnd = previousEnd
    }

    private static func endsSentence(_ character: Character) -> Bool {
        ".!?…".contains(character)
    }
}
