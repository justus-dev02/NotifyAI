//
//  LivePreview.swift
//  NotifyAITranscription
//

import Foundation
import NotifyAICore

/// An update from a preview recognizer.
package enum LivePreviewEvent: Sendable {
    /// Words the preview recognizer will not change any more.
    case finalized(TranscriptSegment)
    /// The preview's current hypothesis after its last finalized words; `nil` clears it.
    case volatile(TranscriptSegment?)
}

/// A fast recognizer that shows what is being said while the actual engine still waits for the
/// end of a phrase.
///
/// Whisper and Parakeet transcribe phrases of 6 to 25 seconds: their text is better, but it
/// appears only after a pause. Apple Speech reports words a fraction of a second after they are
/// spoken. As a preview it fills the gap: its words are shown until the engine has transcribed
/// that stretch of audio, then the engine's text replaces them. The preview never becomes
/// part of the transcript.
package protocol LivePreviewSession: Sendable {
    var events: AsyncStream<LivePreviewEvent> { get }
    func append(_ chunk: AudioChunk) async
    func cancel() async
}

/// The preview text that is still ahead of the engine.
///
/// Keeps the preview's words with their times and drops those the engine has transcribed:
/// a word belongs to the engine once it starts before the end of the audio the engine has
/// processed (`confirmedThrough`). Comparing times instead of text means a word the engine
/// heard differently is still replaced exactly once, never shown twice.
package struct LivePreviewText: Equatable, Sendable {
    private var finalized: [TranscriptSegment] = []
    private var volatile: TranscriptSegment?
    /// Seconds of the recording the engine has transcribed.
    private(set) var confirmedThrough: TimeInterval = 0

    package init() {}

    /// The preview words after `confirmedThrough`, as one line of text.
    package var text: String {
        var pieces: [String] = []
        for segment in finalized + [volatile].compactMap(\.self) {
            pieces.append(contentsOf: pendingPieces(of: segment))
        }
        // Words carry their spaces; where segments meet, two of them may touch.
        return pieces.joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// When the first word of `text` was spoken.
    package var start: TimeInterval? {
        for segment in finalized + [volatile].compactMap(\.self) {
            if segment.words.isEmpty {
                if segment.start >= cutoff { return segment.start }
            } else if let word = segment.words.first(where: { $0.start >= cutoff }) {
                return word.start
            }
        }
        return nil
    }

    /// Applies a preview event.
    package mutating func apply(_ event: LivePreviewEvent) {
        switch event {
        case .finalized(let segment):
            finalized.append(segment)
            volatile = nil
            prune()
        case .volatile(let segment):
            volatile = segment
        }
    }

    /// The engine has transcribed the recording up to `time`.
    package mutating func confirm(through time: TimeInterval) {
        guard time > confirmedThrough else { return }
        confirmedThrough = time
        prune()
    }

    // MARK: - Private

    /// Words that begin before this belong to the engine. The engine's chunks end in a pause
    /// of at least half a second (`SpeechChunker`), so no word straddles the boundary and the
    /// two recognizers' slightly different word times cannot put a word on the wrong side.
    private var cutoff: TimeInterval { confirmedThrough }

    /// The words of `segment` the engine has not transcribed yet. A segment without word
    /// times is kept or dropped as a whole.
    private func pendingPieces(of segment: TranscriptSegment) -> [String] {
        guard !segment.words.isEmpty else {
            return segment.start >= cutoff ? [" " + segment.text] : []
        }
        let pending = segment.words.filter { $0.start >= cutoff }
        guard let first = pending.first else { return [] }
        // Spaces between words belong to the word before; the first pending word gets its own.
        return [" " + first.text] + pending.dropFirst().map(\.text)
    }

    /// Finalized segments that end before the processed audio are completely replaced.
    private mutating func prune() {
        let cutoff = cutoff
        finalized.removeAll { $0.end < cutoff }
    }
}
