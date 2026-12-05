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
/// `[12:34] Budget nochmal prüfen`. A note added afterwards, in the finished note, starts with
/// the day and time it was added and a plus: `[+2026-12-05 14:30] Rückruf vereinbart`. Both
/// are part of the text, so the notes stay plain text that the user can edit, and notes from
/// before stay valid; a line without either is a note without them.
public enum UserNotes {
    /// One note: a line of the notes.
    public struct Entry: Hashable, Sendable {
        /// Seconds into the recording when the note was written; `nil` for notes without one.
        public var time: TimeInterval?
        /// When the note was added to the finished note; `nil` for notes written while
        /// recording or typed into the notes as a whole.
        public var addedAt: Date?
        public var text: String

        public init(time: TimeInterval? = nil, addedAt: Date? = nil, text: String) {
            self.time = time
            self.addedAt = addedAt
            self.text = text
        }

        /// Whether the note was added after the recording.
        public var isAddedLater: Bool { addedAt != nil }

        /// The line as it is stored: `[+2026-12-05 14:30] [12:34] text`, each mark only if
        /// the entry has it.
        public var line: String {
            var marks: [String] = []
            if let addedAt {
                marks.append("[+\(UserNotes.stamp(addedAt))]")
            }
            if let time {
                marks.append("[\(TimeFormatting.timestamp(time))]")
            }
            return (marks + [text]).joined(separator: " ")
        }
    }

    /// The non-empty lines of `notes`, without surrounding blank space, list markers
    /// ("- ", "• ", "1. "), the time they were written and the day they were added.
    public static func lines(of notes: String) -> [String] {
        entries(of: notes).map(\.text)
    }

    /// The notes line by line, each with the time it was written and the day it was added, if
    /// it has them.
    public static func entries(of notes: String) -> [Entry] {
        notes.split(whereSeparator: \.isNewline).compactMap { entry(of: String($0)) }
    }

    /// The notes as they are stored: one line per entry.
    public static func text(of entries: [Entry]) -> String {
        entries
            .map(normalized)
            .filter { !$0.text.isEmpty }
            .map(\.line)
            .joined(separator: "\n")
    }

    /// `notes` with `entry` as a new last line. The lines before stay exactly as they are.
    public static func appending(_ entry: Entry, to notes: String) -> String {
        let entry = normalized(entry)
        guard !entry.text.isEmpty else { return notes }
        let existing = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return existing.isEmpty ? entry.line : existing + "\n" + entry.line
    }

    /// `notes` without the first line that holds `entry`. The other lines stay as they are.
    public static func removing(_ entry: Entry, from notes: String) -> String {
        var lines = notes.split(whereSeparator: \.isNewline).map(String.init)
        guard let index = lines.firstIndex(where: { Self.entry(of: $0) == entry }) else { return notes }
        lines.remove(at: index)
        return lines.joined(separator: "\n")
    }

    /// `notes` with the first line that holds `entry` replaced by `replacement`; an empty
    /// replacement removes the line.
    public static func replacing(_ entry: Entry, with replacement: Entry, in notes: String) -> String {
        let replacement = normalized(replacement)
        guard !replacement.text.isEmpty else { return removing(entry, from: notes) }
        var lines = notes.split(whereSeparator: \.isNewline).map(String.init)
        guard let index = lines.firstIndex(where: { Self.entry(of: $0) == entry }) else { return notes }
        lines[index] = replacement.line
        return lines.joined(separator: "\n")
    }

    // MARK: Lines

    private static func entry(of line: String) -> Entry? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if let marker = text.firstMatch(of: /^(?:[-•*–]\s+|\d+[.)]\s+)+/) {
            text.removeSubrange(marker.range)
        }
        var addedAt: Date?
        if let mark = text.firstMatch(of: /^\[\+(\d{4})-(\d{2})-(\d{2})(?: (\d{1,2}):(\d{2}))?\]\s*/) {
            let components = DateComponents(
                year: Int(mark.output.1),
                month: Int(mark.output.2),
                day: Int(mark.output.3),
                hour: mark.output.4.flatMap { Int($0) } ?? 0,
                minute: mark.output.5.flatMap { Int($0) } ?? 0
            )
            if let date = Calendar.current.date(from: components) {
                addedAt = date
                text.removeSubrange(mark.range)
            }
        }
        var time: TimeInterval?
        if let stamp = text.firstMatch(of: /^\[(?:(\d{1,2}):)?(\d{1,2}):(\d{2})\]\s*/) {
            let hours = stamp.output.1.flatMap { Double($0) } ?? 0
            let minutes = Double(stamp.output.2) ?? 0
            let seconds = Double(stamp.output.3) ?? 0
            time = hours * 3600 + minutes * 60 + seconds
            text.removeSubrange(stamp.range)
        }
        return text.isEmpty ? nil : Entry(time: time, addedAt: addedAt, text: text)
    }

    /// One entry is one line: line breaks inside a note become spaces. The day it was added
    /// is kept to the minute, as it is stored.
    private static func normalized(_ entry: Entry) -> Entry {
        let text = entry.text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return Entry(time: entry.time, addedAt: entry.addedAt.map(toTheMinute), text: text)
    }

    private static func toTheMinute(_ date: Date) -> Date {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return Calendar.current.date(from: parts) ?? date
    }

    /// `2026-12-05 14:30` in the device's time zone: readable in the editor, and the same day
    /// the user saw when adding the note.
    fileprivate static func stamp(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "%04d-%02d-%02d %02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0
        )
    }
}
