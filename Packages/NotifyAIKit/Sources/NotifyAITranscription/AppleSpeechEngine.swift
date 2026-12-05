//
//  AppleSpeechEngine.swift
//  NotifyAITranscription
//

import AVFoundation
import CoreMedia
import NotifyAIAudio
import NotifyAICore
import NotifyAISupport
import OSLog
import Speech

/// Transcription with Apple's `SpeechAnalyzer` and `SpeechTranscriber`.
///
/// Unlike the older `SFSpeechRecognizer`, this API runs fully on device, handles
/// long-form audio and reports word-level timing through `audioTimeRange` attributes.
public final class AppleSpeechEngine: TranscriptionEngine {
    package init() {}

    package let kind = TranscriptionEngineKind.appleSpeech

    package func startLiveSession(options: TranscriptionOptions) async throws -> any LiveTranscriptionSession {
        let locale = try await Self.prepare(language: options.language)
        return try await AppleSpeechLiveSession.start(locale: locale, vocabulary: options.vocabulary)
    }

    package func transcribeFile(
        at url: URL,
        options: TranscriptionOptions,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [TranscriptSegment] {
        let locale = try await Self.prepare(language: options.language)
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )

        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            throw TranscriptionError.unreadableAudio
        }
        let duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate

        let results = transcriber.results
        let collector = Task {
            var segments: [TranscriptSegment] = []
            for try await result in results {
                guard let segment = Self.segment(from: result) else { continue }
                segments.append(segment)
                if duration > 0 {
                    progress(min(1, segment.end / duration))
                }
            }
            return segments
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await Self.apply(options.vocabulary, to: analyzer)
        do {
            try await withTaskCancellationHandler {
                if let lastSampleTime = try await analyzer.analyzeSequence(from: audioFile) {
                    try await analyzer.finalizeAndFinish(through: lastSampleTime)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            collector.cancel()
            throw error
        }
        return Transcript.normalized(try await collector.value)
    }

    // MARK: - Shared helpers

    /// Resolves the locale and makes sure the on-device speech model is installed.
    /// The user's terms as contextual strings: the recognizer prefers these spellings.
    static func apply(_ vocabulary: CustomVocabulary, to analyzer: SpeechAnalyzer) async throws {
        guard !vocabulary.isEmpty else { return }
        let context = AnalysisContext()
        context.contextualStrings[.general] = vocabulary.terms
        try await analyzer.setContext(context)
    }

    static func prepare(language: TranscriptionLanguage) async throws -> Locale {
        // SpeechAnalyzer itself runs on device; asking once keeps behaviour identical on
        // systems that still gate it behind the speech-recognition permission.
        await SpeechRecognitionPermission.request()

        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else {
            throw TranscriptionError.languageNotSupported(language.displayName)
        }
        try await installAssetsIfNeeded(for: locale)
        return locale
    }

    public static func assetStatus(for language: TranscriptionLanguage) async -> AssetInventory.Status {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else {
            return .unsupported
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        return await AssetInventory.status(forModules: [transcriber])
    }

    /// Language packs this app has reserved. Downloading a pack reserves its locale for
    /// the app; the system keeps reserved packs installed.
    public static var reservedLocales: [Locale] {
        get async { await AssetInventory.reservedLocales }
    }

    /// Gives up the app's reservations. The system removes a pack once no app reserves it,
    /// and downloads it again when it is needed.
    /// - Returns: The number of released language packs.
    @discardableResult
    public static func releaseReservedLocales() async -> Int {
        var released = 0
        for locale in await AssetInventory.reservedLocales where await AssetInventory.release(reservedLocale: locale) {
            released += 1
        }
        Logger.transcription.info("Released \(released, privacy: .public) speech language packs")
        return released
    }

    /// Downloads Apple's speech model for `locale` if it is missing. This is a one-time
    /// system download; audio is never sent anywhere.
    public static func installAssetsIfNeeded(for locale: Locale) async throws {
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed:
            return
        case .unsupported:
            throw TranscriptionError.speechAssetsUnavailable
        case .supported, .downloading:
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Logger.transcription.info("Installing speech assets for \(locale.identifier, privacy: .public)")
                try await request.downloadAndInstall()
            }
        @unknown default:
            return
        }
    }

    /// Converts a finalized recognizer result into a segment with word timing.
    static func segment(from result: SpeechTranscriber.Result) -> TranscriptSegment? {
        let text = String(result.text.characters)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        // Runs without a time range (spaces, punctuation) are attached to the neighbouring
        // word so that concatenating the words reproduces the text exactly.
        var words: [TranscriptWord] = []
        var pendingPrefix = ""
        for run in result.text.runs {
            let runText = String(result.text[run.range].characters)
            if let timeRange = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] {
                words.append(TranscriptWord(
                    text: pendingPrefix + runText,
                    start: timeRange.start.seconds,
                    end: timeRange.end.seconds
                ))
                pendingPrefix = ""
            } else if words.isEmpty {
                pendingPrefix += runText
            } else {
                words[words.count - 1].text += runText
            }
        }

        let start = result.range.start.seconds
        let end = result.range.end.seconds
        return TranscriptSegment(
            start: start.isFinite ? start : 0,
            end: end.isFinite ? end : start,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            words: words
        )
    }
}

// MARK: - Live session

/// How a live analyzer reports: words a fraction of a second after they are spoken.
///
/// `volatileResults` streams the running hypothesis; `fastResults` makes the recognizer commit
/// to it sooner instead of waiting for more context, the way Apple's own apps show live
/// transcripts. The finalized results that replace the hypothesis stay just as accurate:
/// they are decided with the whole phrase. `audioTimeRange` gives every word its time.
private enum LiveReporting {
    static let options: Set<SpeechTranscriber.ReportingOption> = [.volatileResults, .fastResults]
}

/// Streams audio into a `SpeechAnalyzer` and hands every result to `onResult`.
/// Shared by the live transcript and the preview.
private actor AppleSpeechStream {
    private let inputStream: AsyncStream<AnalyzerInput>
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let converter: PCMConverter
    private let resultsTask: Task<[TranscriptSegment], any Error>
    private var isFinished = false

    /// - Parameter onResult: Called for every result, volatile and final, in order.
    /// - Returns: The running stream; its `finish()` returns the finalized segments.
    static func start(
        locale: Locale,
        vocabulary: CustomVocabulary,
        onResult: @escaping @Sendable (SpeechTranscriber.Result) -> Void
    ) async throws -> AppleSpeechStream {
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: LiveReporting.options,
            attributeOptions: [.audioTimeRange]
        )
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await AppleSpeechEngine.apply(vocabulary, to: analyzer)
        let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            ?? AudioFormat.makeProcessingFormat()
        try await analyzer.prepareToAnalyze(in: analyzerFormat)

        let stream = try AppleSpeechStream(analyzer: analyzer, results: transcriber.results, analyzerFormat: analyzerFormat, onResult: onResult)
        try await stream.startAnalyzing()
        return stream
    }

    private init(
        analyzer: SpeechAnalyzer,
        results: some AsyncSequence<SpeechTranscriber.Result, any Error> & Sendable,
        analyzerFormat: AVAudioFormat,
        onResult: @escaping @Sendable (SpeechTranscriber.Result) -> Void
    ) throws {
        let (inputStream, inputContinuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.analyzer = analyzer
        self.converter = try PCMConverter(to: analyzerFormat)
        self.inputStream = inputStream
        self.inputContinuation = inputContinuation
        self.resultsTask = Task {
            var segments: [TranscriptSegment] = []
            for try await result in results {
                if result.isFinal, let segment = AppleSpeechEngine.segment(from: result) {
                    segments.append(segment)
                }
                onResult(result)
            }
            return segments
        }
    }

    private func startAnalyzing() async throws {
        try await analyzer.start(inputSequence: inputStream)
    }

    func append(_ chunk: AudioChunk) {
        guard !isFinished else { return }
        do {
            let buffer = try converter.convert(chunk.samples)
            let startTime = CMTime(value: chunk.startFrame, timescale: CMTimeScale(AudioFormat.sampleRate))
            inputContinuation.yield(AnalyzerInput(buffer: buffer, bufferStartTime: startTime))
        } catch {
            Logger.transcription.error("Converting audio for Apple Speech failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Transcribes the remaining audio and returns every finalized segment.
    func finish() async throws -> [TranscriptSegment] {
        guard !isFinished else { return try await resultsTask.value }
        isFinished = true
        inputContinuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return Transcript.normalized(try await resultsTask.value)
    }

    func cancel() async {
        guard !isFinished else { return }
        isFinished = true
        inputContinuation.finish()
        await analyzer.cancelAndFinishNow()
        resultsTask.cancel()
    }
}

/// The live transcript with Apple Speech: finalized segments plus the running hypothesis.
private final class AppleSpeechLiveSession: LiveTranscriptionSession {
    let events: AsyncStream<LiveTranscriptionEvent>
    let reportsWordsWhileSpoken = true
    private let eventContinuation: AsyncStream<LiveTranscriptionEvent>.Continuation
    private let stream: AppleSpeechStream

    static func start(locale: Locale, vocabulary: CustomVocabulary) async throws -> AppleSpeechLiveSession {
        let (events, continuation) = AsyncStream.makeStream(of: LiveTranscriptionEvent.self)
        let stream = try await AppleSpeechStream.start(locale: locale, vocabulary: vocabulary) { result in
            if result.isFinal {
                if let segment = AppleSpeechEngine.segment(from: result) {
                    continuation.yield(.finalized([segment]))
                }
                continuation.yield(.volatile("", start: nil))
            } else {
                let start = result.range.start.seconds
                continuation.yield(.volatile(String(result.text.characters), start: start.isFinite ? start : nil))
            }
        }
        return AppleSpeechLiveSession(events: events, continuation: continuation, stream: stream)
    }

    private init(events: AsyncStream<LiveTranscriptionEvent>, continuation: AsyncStream<LiveTranscriptionEvent>.Continuation, stream: AppleSpeechStream) {
        self.events = events
        self.eventContinuation = continuation
        self.stream = stream
    }

    func append(_ chunk: AudioChunk) async {
        await stream.append(chunk)
    }

    func finish() async throws -> [TranscriptSegment] {
        defer { eventContinuation.finish() }
        return try await stream.finish()
    }

    func cancel() async {
        await stream.cancel()
        eventContinuation.finish()
    }
}

/// Apple Speech as the preview of a phrase-wise engine (`LivePreviewSession`).
private final class AppleSpeechPreviewSession: LivePreviewSession {
    let events: AsyncStream<LivePreviewEvent>
    private let eventContinuation: AsyncStream<LivePreviewEvent>.Continuation
    private let stream: AppleSpeechStream

    static func start(locale: Locale, vocabulary: CustomVocabulary) async throws -> AppleSpeechPreviewSession {
        let (events, continuation) = AsyncStream.makeStream(of: LivePreviewEvent.self)
        let stream = try await AppleSpeechStream.start(locale: locale, vocabulary: vocabulary) { result in
            let segment = AppleSpeechEngine.segment(from: result)
            if result.isFinal {
                if let segment {
                    continuation.yield(.finalized(segment))
                } else {
                    continuation.yield(.volatile(nil))
                }
            } else {
                continuation.yield(.volatile(segment))
            }
        }
        return AppleSpeechPreviewSession(events: events, continuation: continuation, stream: stream)
    }

    private init(events: AsyncStream<LivePreviewEvent>, continuation: AsyncStream<LivePreviewEvent>.Continuation, stream: AppleSpeechStream) {
        self.events = events
        self.eventContinuation = continuation
        self.stream = stream
    }

    func append(_ chunk: AudioChunk) async {
        await stream.append(chunk)
    }

    func cancel() async {
        await stream.cancel()
        eventContinuation.finish()
    }
}

extension AppleSpeechEngine {
    /// A preview for Whisper and Parakeet, or `nil` when Apple Speech cannot provide one
    /// without a download: the language is not supported or its speech pack is not
    /// installed, or speech recognition was denied. A preview never asks for permission or
    /// downloads anything on its own.
    package static func startPreview(language: TranscriptionLanguage, vocabulary: CustomVocabulary) async -> (any LivePreviewSession)? {
        guard SpeechRecognitionPermission.state != .denied,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale)
        else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else { return nil }
        do {
            return try await AppleSpeechPreviewSession.start(locale: locale, vocabulary: vocabulary)
        } catch {
            Logger.transcription.info("No live preview: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

// MARK: - Format conversion

/// Converts 16 kHz Float32 mono samples into the analyzer's preferred format.
private final class PCMConverter {
    private let inputFormat = AudioFormat.makeProcessingFormat()
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    package init(to outputFormat: AVAudioFormat) throws {
        self.outputFormat = outputFormat
        if outputFormat == inputFormat {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
                throw AudioRecorderError.converterUnavailable
            }
            self.converter = converter
        }
    }

    func convert(_ samples: [Float]) throws -> AVAudioPCMBuffer {
        guard let input = AVAudioPCMBuffer.mono(samples, format: inputFormat) else {
            throw AudioRecorderError.converterUnavailable
        }
        guard let converter else { return input }

        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            throw AudioRecorderError.converterUnavailable
        }
        var didProvideInput = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if didProvideInput {
                inputStatus.pointee = .noDataNow
                return nil
            }
            didProvideInput = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error {
            throw conversionError ?? AudioRecorderError.converterUnavailable
        }
        return output
    }
}
