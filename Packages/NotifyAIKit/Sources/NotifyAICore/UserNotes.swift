//
//  UserNotes.swift
//  NotifyAICore
//

import Foundation

/// The notes a user writes themselves, next to what was recorded.
///
/// They are free text: usually one thought per line, often with list markers. Summaries,
/// exports and the search treat each line as one statement.
///
/// A note written during a recording starts with the moment it was written, in brackets:
/// `[12:34] Budget nochmal prüfen`. The time is part of the text, so the notes stay plain text
/// that the user can edit, and notes from before stay valid; a line without a time is a note
/// without one.
public enum UserNotes {
    /// One note: a line of the notes.
    public struct Entry: Hashable, Sendable {
        /// Seconds into the recording when the note was written; `nil` for notes without one.
        public var time: TimeInterval?
        public var text: String

        public init(time: TimeInterval?, text: String) {
            self.time = time
            self.text = text
        }

        /// The line as it is stored: `[12:34] text`, or the text alone.
        public var line: String {
            guard let time else { return text }
            return "[\(TimeFormatting.timestamp(time))] \(text)"
        }
    }

    /// The non-empty lines of `notes`, without surrounding blank space, list markers
    /// ("- ", "• ", "1. ") and the time they were written.
    public static func lines(of notes: String) -> [String] {
        entries(of: notes).map(\.text)
    }

    /// The notes line by line, each with the time it was written, if it has one.
    public static func entries(of notes: String) -> [Entry] {
        notes.split(whereSeparator: \.isNewline).compactMap { line in
            var text = line.trimmingCharacters(in: .whitespaces)
            if let marker = text.firstMatch(of: /^(?:[-•*–]\s+|\d+[.)]\s+)+/) {
                text.removeSubrange(marker.range)
            }
            var time: TimeInterval?
            if let stamp = text.firstMatch(of: /^\[(?:(\d{1,2}):)?(\d{1,2}):(\d{2})\]\s*/) {
                let hours = stamp.output.1.flatMap { Double($0) } ?? 0
                let minutes = Double(stamp.output.2) ?? 0
                let seconds = Double(stamp.output.3) ?? 0
                time = hours * 3600 + minutes * 60 + seconds
                text.removeSubrange(stamp.range)
            }
            return text.isEmpty ? nil : Entry(time: time, text: text)
        }
    }

    /// The notes as they are stored: one line per entry.
    public static func text(of entries: [Entry]) -> String {
        entries
            .map { entry in
                // One entry is one line: line breaks inside a note become spaces.
                let text = entry.text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                return Entry(time: entry.time, text: text)
            }
            .filter { !$0.text.isEmpty }
            .map(\.line)
            .joined(separator: "\n")
    }
}
