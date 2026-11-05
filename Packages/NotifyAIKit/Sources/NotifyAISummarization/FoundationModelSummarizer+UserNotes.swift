//
//  FoundationModelSummarizer+UserNotes.swift
//  NotifyAISummarization
//

import Foundation
import NotifyAICore
import OSLog

/// The notes the user wrote themselves, sent along with a summary within a fixed token budget.
extension FoundationModelSummarizer {
    /// At most this much of the input budget goes to the user's own notes.
    static let userNotesBudget = 500

    /// The user's notes as a prompt section, limited to `userNotesBudget` tokens so the
    /// request cannot exceed the context window. Whole lines are kept in the order they were
    /// written; a line that does not fit is left out, a first line that is longer than the
    /// budget is cut.
    /// - Returns: The section (empty without notes), its size and how many non-empty lines
    ///   did not fit.
    func userNotesSection(_ notes: String, measure: @escaping TextChunker.Measure) async -> (text: String, tokens: Int, omitted: Int) {
        let candidates = notes
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !candidates.isEmpty else { return ("", 0, 0) }
        let header = "\n\nThe user wrote these notes themselves. They are as important as the text; make sure their content is reflected:"
        var used = await measure(header)
        var lines: [String] = []
        for candidate in candidates {
            var line = "\n- \(candidate)"
            var size = await measure(line)
            if lines.isEmpty, used + size > Self.userNotesBudget {
                let remaining = Self.userNotesBudget - used
                guard remaining > 0, let cut = await TextChunker(budget: remaining, measure: measure).chunks(of: candidate).first else { continue }
                line = "\n- \(cut)"
                size = await measure(line)
            }
            guard used + size <= Self.userNotesBudget else { continue }
            lines.append(line)
            used += size
        }
        let omitted = candidates.count - lines.count
        if omitted > 0 {
            Logger.summarization.info("\(omitted, privacy: .public) lines of the user's notes did not fit into the request")
        }
        guard !lines.isEmpty else { return ("", 0, omitted) }
        return (header + lines.joined(), used, omitted)
    }
}
