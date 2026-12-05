//
//  ChunkedTranscription.swift
//  NotifyAITranscription
//

import Foundation
import NotifyAIAudio
import NotifyAICore
import NotifyAISupport
import Synchronization

/// The path Whisper and Parakeet share, for live audio and files: `SpeechChunker` cuts
/// phrase-sized chunks, `SpeechDetector` lets only chunks with speech through, and the engine
/// transcribes them. Recognizers invent text for silence and noise, so audio without speech
/// never reaches them.
enum ChunkedTranscription {
    /// Transcribes `[AudioChunk]` into segments on the recording timeline.
    typealias Transcribe = @Sendable ([AudioChunk]) async throws -> [TranscriptSegment]

    /// Reads the file block by block and transcribes it like a live recording.
    package static func transcribeFile(
        at url: URL,
        speechDetector: SpeechDetector,
        progress: @escaping @Sendable (Double) -> Void,
        transcribe: Transcribe
    ) async throws -> [TranscriptSegment] {
        var chunker = SpeechChunker()
        var position: Int64 = 0
        var segments: [TranscriptSegment] = []
        try await MonoAudioFile.forEachBlock(in: url) { block, fraction in
            let chunks = chunker.append(AudioChunk(samples: block, startFrame: position))
            position += Int64(block.count)
            segments += try await transcribe(chunks.filter { speechDetector.containsSpeech($0.samples) })
            progress(fraction)
        }
        if let tail = chunker.flush(), speechDetector.containsSpeech(tail.samples) {
            segments += try await transcribe([tail])
        }
        progress(1)
        return Transcript.normalized(segments)
    }
}

/// Cuts the live audio into phrase-sized chunks and transcribes them one after another;
/// chunks without speech are skipped.
///
/// Each chunk is transcribed exactly once, so the work grows linearly with the recording.
/// If transcription falls behind, chunks queue up; the session reports how much audio is
/// waiting (`.backlog`), so the feed can give up on live transcription before the queue
/// grows without bound. Whatever is queued is completed in `finish()`.
///
/// With a `LivePreviewSession` the words appear while they are spoken: the preview's text
/// for the audio the engine has not transcribed yet is the session's volatile text, and each
/// transcribed chunk replaces the preview words it covers (`LivePreviewText`).
actor ChunkedLiveSession: LiveTranscriptionSession {
    /// Runs the session's whole work while the engine keeps its model loaded.
    typealias KeepModelLoaded = @Sendable (_ work: @Sendable () async throws -> [TranscriptSegment]) async throws -> [TranscriptSegment]

    nonisolated let events: AsyncStream<LiveTranscriptionEvent>
    /// With a preview, words appear while they are spoken.
    nonisolated let reportsWordsWhileSpoken: Bool

    private let eventContinuation: AsyncStream<LiveTranscriptionEvent>.Continuation
    private let chunkContinuation: AsyncStream<AudioChunk>.Continuation
    private let worker: Task<[TranscriptSegment], any Error>
    /// Seconds of audio handed to the worker and not transcribed yet.
    private let queue: QueuedAudio
    private let preview: (any LivePreviewSession)?
    private let previewText: SharedPreviewText
    private let previewTask: Task<Void, Never>?
    private var chunker = SpeechChunker()
    private var isFinished = false

    package init(
        speechDetector: SpeechDetector,
        preview: (any LivePreviewSession)? = nil,
        keepingModelLoaded keepLoaded: @escaping KeepModelLoaded,
        transcribe: @escaping ChunkedTranscription.Transcribe
    ) {
        let (events, eventContinuation) = AsyncStream.makeStream(of: LiveTranscriptionEvent.self)
        let (chunks, chunkContinuation) = AsyncStream.makeStream(of: AudioChunk.self)
        let queue = QueuedAudio()
        let previewText = SharedPreviewText(events: eventContinuation)
        self.events = events
        self.eventContinuation = eventContinuation
        self.chunkContinuation = chunkContinuation
        self.queue = queue
        self.preview = preview
        self.reportsWordsWhileSpoken = preview != nil
        self.previewText = previewText
        self.previewTask = preview.map { preview in
            Task {
                for await event in preview.events {
                    previewText.update { $0.apply(event) }
                }
            }
        }
        self.worker = Task {
            try await keepLoaded {
                var transcript: [TranscriptSegment] = []
                for await chunk in chunks {
                    try Task.checkCancellation()
                    let segments = speechDetector.containsSpeech(chunk.samples) ? try await transcribe([chunk]) : []
                    transcript.append(contentsOf: segments)
                    if !segments.isEmpty {
                        eventContinuation.yield(.finalized(segments))
                    }
                    // The engine's text for this stretch replaces the preview's words.
                    previewText.update { $0.confirm(through: chunk.startTime + chunk.duration) }
                    let remaining = queue.remove(chunk.duration)
                    eventContinuation.yield(.backlog(remaining))
                }
                return transcript
            }
        }
    }

    func append(_ chunk: AudioChunk) async {
        guard !isFinished else { return }
        for completed in chunker.append(chunk) {
            chunkContinuation.yield(completed)
            let queued = queue.add(completed.duration)
            eventContinuation.yield(.backlog(queued))
        }
        await preview?.append(chunk)
    }

    func finish() async throws -> [TranscriptSegment] {
        guard !isFinished else { return try await worker.value }
        isFinished = true
        // From here on the engine's text is complete; the preview has nothing left to show.
        await stopPreview()
        if let tail = chunker.flush() {
            chunkContinuation.yield(tail)
        }
        chunkContinuation.finish()
        defer { eventContinuation.finish() }
        return Transcript.normalized(try await worker.value)
    }

    func cancel() async {
        guard !isFinished else { return }
        isFinished = true
        await stopPreview()
        chunkContinuation.finish()
        worker.cancel()
        eventContinuation.finish()
    }

    private func stopPreview() async {
        await preview?.cancel()
        previewTask?.cancel()
        previewText.update { $0 = LivePreviewText() }
    }
}

/// The preview text, changed by the preview's events and the worker's progress. Each change
/// publishes the new volatile text under the lock, so the text arrives in the order it changed.
private final class SharedPreviewText: Sendable {
    private let state = Mutex(LivePreviewText())
    private let events: AsyncStream<LiveTranscriptionEvent>.Continuation

    init(events: AsyncStream<LiveTranscriptionEvent>.Continuation) {
        self.events = events
    }

    func update(_ change: (inout LivePreviewText) -> Void) {
        state.withLock { preview in
            let before = preview.text
            change(&preview)
            let after = preview.text
            if after != before {
                events.yield(.volatile(after, start: preview.start))
            }
        }
    }
}

/// Seconds of audio waiting for the worker; shared by the session and its worker.
private final class QueuedAudio: Sendable {
    private let seconds = Mutex<TimeInterval>(0)

    func add(_ duration: TimeInterval) -> TimeInterval {
        seconds.withLock { seconds in
            seconds += duration
            return seconds
        }
    }

    package func remove(_ duration: TimeInterval) -> TimeInterval {
        seconds.withLock { seconds in
            seconds = max(0, seconds - duration)
            return seconds
        }
    }
}
