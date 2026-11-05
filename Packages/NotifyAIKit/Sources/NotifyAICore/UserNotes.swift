//
//  UserNotes.swift
//  NotifyAICore
//

import Foundation

/// The notes a user writes themselves, next to what was recorded.
///
/// They are free text: usually one thought per line, often with list markers. Summaries,
/// exports and the search treat each line as one statement.
public enum UserNotes {
    /// The non-empty lines of `notes`, without surrounding blank space and list markers
    /// ("- ", "• ", "1. ").
    public static func lines(of notes: String) -> [String] {
        notes.split(whereSeparator: \.isNewline).compactMap { line in
            var text = line.trimmingCharacters(in: .whitespaces)
            if let marker = text.firstMatch(of: /^(?:[-•*–]\s+|\d+[.)]\s+)+/) {
                text.removeSubrange(marker.range)
            }
            return text.isEmpty ? nil : text
        }
    }
}
