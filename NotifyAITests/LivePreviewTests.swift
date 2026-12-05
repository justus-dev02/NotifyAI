//
//  LivePreviewTests.swift
//  NotifyAITests
//

import Foundation
@testable import NotifyAICore
@testable import NotifyAITranscription
import Synchronization
import Testing

/// Words with times, as Apple Speech reports them: spaces belong to the word before.
private func segment(_ words: [(String, TimeInterval)]) -> TranscriptSegment {
    let timed = words.map { TranscriptWord(text: $0.0, start: $0.1, end: $0.1 + 0.3) }
    return TranscriptSegment(
        start: timed.first?.start ?? 0,
        end: timed.last?.end ?? 0,
        text: timed.map(\.text).joined().trimmingCharacters(in: .whitespaces),
        words: timed
    )
}

@Suite("Live preview text")
struct LivePreviewTextTests {
    @Test("Finalized and volatile preview words read as one line")
    func joinsFinalizedAndVolatile() {
        var preview = LivePreviewText()
        preview.apply(.finalized(segment([("Hallo ", 1.0), ("zusammen.", 1.4)])))
        preview.apply(.volatile(segment([("Wie ", 2.5), ("geht's", 2.8)])))
        #expect(preview.text == "Hallo zusammen. Wie geht's")
    }

    @Test("Words the engine transcribed leave the preview, word by word")
    func dropsConfirmedWords() {
        var preview = LivePreviewText()
        preview.apply(.finalized(segment([("Das ", 5.0), ("Budget ", 5.4), ("steht.", 5.9)])))
        preview.apply(.volatile(segment([("Und ", 7.0), ("dann", 7.3)])))

        // The engine's chunk ended in the middle of the first segment.
        preview.confirm(through: 5.5)
        #expect(preview.text == "steht. Und dann")

        preview.confirm(through: 7.1)
        #expect(preview.text == "dann")
    }

    @Test("A word just before the end of the processed audio belongs to the engine")
    func toleratesBoundaries() {
        var preview = LivePreviewText()
        preview.apply(.volatile(segment([("Ende ", 9.95), ("neu", 10.5)])))
        preview.confirm(through: 10.0)
        #expect(preview.text == "neu")
    }

    @Test("The engine's progress never moves backwards")
    func confirmationIsMonotonic() {
        var preview = LivePreviewText()
        preview.confirm(through: 8)
        preview.confirm(through: 3)
        preview.apply(.volatile(segment([("früher", 5)])))
        #expect(preview.text.isEmpty)
    }

    @Test("A finalized result without words clears the hypothesis")
    func clearsVolatile() {
        var preview = LivePreviewText()
        preview.apply(.volatile(segment([("ähm", 1)])))
        preview.apply(.volatile(nil))
        #expect(preview.text.isEmpty)
    }
}

/// A preview whose events the test sends.
private final class ScriptedPreview: LivePreviewSession {
    let events: AsyncStream<LivePreviewEvent>
    private let continuation: AsyncStream<LivePreviewEvent>.Continuation
    private let received = Mutex<Int>(0)
    private let cancelled = Mutex(false)

    init() {
        (events, continuation) = AsyncStream.makeStream(of: LivePreviewEvent.self)
    }

    var receivedChunks: Int { received.withLock { $0 } }
    var isCancelled: Bool { cancelled.withLock { $0 } }

    func send(_ event: LivePreviewEvent) {
        continuation.yield(event)
    }

    func append(_ chunk: AudioChunk) async {
        received.withLock { $0 += 1 }
    }

    func cancel() async {
        cancelled.withLock { $0 = true }
        continuation.finish()
    }
}

/// Reads the session's events in order until one matches.
private struct EventReader {
    var iterator: AsyncStream<LiveTranscriptionEvent>.Iterator
    private(set) var finalizedTexts: [String] = []

    init(_ events: AsyncStream<LiveTranscriptionEvent>) {
        iterator = events.makeAsyncIterator()
    }

    /// The volatile texts up to and including the first that equals `expected`, or all of
    /// them when the stream ends first.
    mutating func volatileTexts(until expected: String) async -> [String] {
        var texts: [String] = []
        while let event = await iterator.next() {
            switch event {
            case .volatile(let text, _):
                texts.append(text)
                if text == expected { return texts }
            case .finalized(let segments):
                finalizedTexts += segments.map(\.text)
            case .backlog:
                break
            }
        }
        return texts
    }
}

@Suite("Phrase-wise live transcription with a preview")
struct ChunkedPreviewTests {
    private var acceptingDetector: SpeechDetector {
        var detector = SpeechDetector()
        detector.classify = { _ in 1 }
        return detector
    }

    /// A phrase, a pause and the start of the next phrase: the chunker cuts in the pause.
    private var phrase: [Float] {
        let voice = Signal.voice(seconds: 7, frequency: 140, overtoneDecay: 0.7)
        return voice + Signal.silence(seconds: 1) + voice.prefix(Int(2 * Signal.sampleRate))
    }

    @Test("Preview words show at once and give way to the engine's text")
    func previewThenEngine() async throws {
        let preview = ScriptedPreview()
        let session = ChunkedLiveSession(
            speechDetector: acceptingDetector,
            preview: preview,
            keepingModelLoaded: { work in try await work() },
            transcribe: { chunks in
                chunks.map { TranscriptSegment(start: $0.startTime, end: $0.startTime + $0.duration, text: "Satz der Engine.") }
            }
        )
        var reader = EventReader(session.events)

        // Spoken words arrive from the preview long before the engine has a phrase.
        preview.send(.finalized(segment([("Hallo ", 1.0), ("zusammen.", 1.5)])))
        preview.send(.volatile(segment([("Später", 8.4)])))
        let shown = await reader.volatileTexts(until: "Hallo zusammen. Später")
        #expect(shown.last == "Hallo zusammen. Später")
        #expect(reader.finalizedTexts.isEmpty)

        // Seven seconds of voice and a pause: the chunker hands the engine its first phrase.
        let chunks = Signal.chunks(of: phrase)
        for chunk in chunks {
            await session.append(chunk)
        }
        // The engine's text replaces the preview's words of that phrase; the later word stays.
        let afterPhrase = await reader.volatileTexts(until: "Später")
        #expect(afterPhrase.last == "Später")
        #expect(reader.finalizedTexts == ["Satz der Engine."])
        #expect(preview.receivedChunks == chunks.count)

        let transcript = try await session.finish()
        #expect(transcript.first?.text == "Satz der Engine.")
        #expect(preview.isCancelled)
        // Once finished, nothing of the preview remains.
        let afterFinish = await reader.volatileTexts(until: "")
        #expect(afterFinish.last?.isEmpty == true)
    }

    @Test("Without a preview, phrase-wise engines report no volatile text")
    func noPreview() async throws {
        let session = ChunkedLiveSession(
            speechDetector: acceptingDetector,
            keepingModelLoaded: { work in try await work() },
            transcribe: { _ in [] }
        )
        var reader = EventReader(session.events)
        for chunk in Signal.chunks(of: phrase) {
            await session.append(chunk)
        }
        _ = try await session.finish()
        let texts = await reader.volatileTexts(until: "\u{0}")
        #expect(texts.isEmpty)
    }
}
