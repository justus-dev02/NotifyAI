//
//  NeuralSpeakerDiarizer.swift
//  NotifyAISpeakers
//

import Accelerate
import CoreML
import FluidAudio
import Foundation
import NotifyAICore
import NotifyAINeuralModels
import NotifyAISupport
import OSLog

/// Speaker diarization with neural models on the Neural Engine (FluidAudio's offline pipeline,
/// the Core ML port of pyannote): powerset segmentation in 10 s windows, a WeSpeaker voice
/// embedding per speaker and window, PLDA scoring and VBx clustering.
///
/// Besides the turns it returns a voice print per speaker: the duration-weighted mean of the
/// speaker's embeddings, L2-normalized. Voice prints of the same person in different
/// recordings are close (cosine similarity), which `VoiceRecognition` uses to put names on
/// speakers.
///
/// The models are loaded only from the downloaded folder, never fetched implicitly; without
/// them diarization throws `NeuralModelError.notInstalled`. The file is converted to 16 kHz
/// into a memory-mapped temporary file (4 bytes per sample) instead of being loaded, so a long
/// recording needs disk space, not memory. Recordings of more than an hour are diarized in
/// sections (`DiarizationSections`), because FluidAudio's own results grow with the length.
package struct NeuralSpeakerDiarizer: SpeakerDiarizing, NeuralModelUsage {
    package let model = NeuralSpeechModel.speakers
    private let store: NeuralModelStore
    private let models: LoadedModel<OfflineDiarizerModels>

    package init(store: NeuralModelStore) {
        self.store = store
        models = LoadedModel(name: "speaker") {
            try Self.loadModels(from: store)
        }
    }

    /// FluidAudio's defaults with one change measured on AMI (ml/evaluate_diarization.py, one meeting
    /// of each of the four speaker groups, collar 0.25 s): the shortest segment that gets a voice
    /// embedding is 0.5 s instead of 1 s. That lowers the diarization error rate from 12.2 % to
    /// 11.6 %, in every one of the four meetings; 1.5 s raises it to 13.7 %. The clustering
    /// threshold (0.5 to 0.8) changes nothing measurable. The voice prints for recognition stay
    /// the same: same speakers in two meetings 0.92 to 0.97, different speakers 0.32 at most.
    package static var configuration: OfflineDiarizerConfig {
        var configuration = OfflineDiarizerConfig.default
        configuration.embedding.minSegmentDurationSeconds = 0.5
        return configuration
    }

    var isInstalled: Bool { store.isInstalled(model) }
    package var isInUse: Bool { get async { await models.isInUse } }

    package func unloadModel() async {
        await models.unload()
    }

    /// Releases the models now instead of after the idle delay, unless a job uses them.
    package func releaseIfIdle(reason: String) async {
        await models.unloadIfIdle(reason: reason)
    }

    package func diarize(audioAt url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Diarization {
        guard isInstalled else { throw NeuralModelError.notInstalled(model) }
        progress(0)
        let segments = try await models.use { loaded in
            try await BackgroundWork.run(priority: .utility) {
                try await Self.segments(of: url, models: loaded) { progress(0.95 * $0) }
            }
        }
        try Task.checkCancellation()
        let diarization = Self.diarization(from: segments)
        progress(1)
        return diarization
    }

    /// Diarizes the file section by section (`DiarizationSections`), so the memory does not grow
    /// with the length of the recording. A recording of up to one section stays in one piece.
    static func segments(
        of url: URL,
        models: OfflineDiarizerModels,
        maximumSectionDuration: TimeInterval = DiarizationSections.maximumDuration,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [DiarizedSegment] {
        let configuration = configuration
        let sampleRate = configuration.segmentation.sampleRate
        let (source, loadSeconds) = try AudioSourceFactory().makeDiskBackedSource(from: url, targetSampleRate: sampleRate)
        defer { source.cleanup() }

        let sections = DiarizationSections.ranges(
            sampleCount: source.sampleCount,
            maximumSamples: Int(maximumSectionDuration * Double(sampleRate))
        )
        var voices = SectionVoices()
        var segments: [DiarizedSegment] = []
        var hasSpeech = false
        for (index, range) in sections.enumerated() {
            try Task.checkCancellation()
            let manager = OfflineDiarizerManager(config: configuration)
            manager.initialize(models: models)
            do {
                let result = try await manager.process(
                    audioSource: SectionAudioSource(base: source, range: range),
                    audioLoadingSeconds: loadSeconds
                ) { processed, total in
                    progress((Double(index) + Double(processed) / Double(max(total, 1))) / Double(sections.count))
                }
                hasSpeech = true
                let found = result.segments.map {
                    DiarizedSegment(
                        speakerID: $0.speakerId,
                        start: TimeInterval($0.startTimeSeconds),
                        end: TimeInterval($0.endTimeSeconds),
                        embedding: $0.embedding
                    )
                }
                segments += voices.add(found, offset: Double(range.lowerBound) / Double(sampleRate))
            } catch OfflineDiarizationError.noSpeechDetected {
                // A silent section, e.g. a long break, is no reason to give up on the others.
                continue
            }
        }
        guard hasSpeech else { throw OfflineDiarizationError.noSpeechDetected }
        return segments
    }

    /// One segment of FluidAudio's result, without its types.
    package struct DiarizedSegment: Sendable {
        let speakerID: String
        let start: TimeInterval
        let end: TimeInterval
        let embedding: [Float]
    }

    /// Turns and voice prints from the segments. Speakers are numbered by their first
    /// appearance; a speaker with less than `minimumSpeech` in total is noise (a cough, a
    /// door) and is left out.
    package static func diarization(from segments: [DiarizedSegment], minimumSpeech: TimeInterval = 1) -> Diarization {
        let byStart = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        let durations = Dictionary(grouping: byStart, by: \.speakerID).mapValues { $0.reduce(0) { $0 + $1.end - $1.start } }
        let kept = byStart.filter { durations[$0.speakerID, default: 0] >= minimumSpeech }

        var numbers: [String: Int] = [:]
        var turns: [SpeakerTurn] = []
        var sums: [Int: [Float]] = [:]
        for segment in kept {
            let speaker = numbers[segment.speakerID] ?? {
                let number = numbers.count
                numbers[segment.speakerID] = number
                return number
            }()
            if var last = turns.last, last.speaker == speaker, segment.start <= last.end + 0.5 {
                last.end = max(last.end, segment.end)
                turns[turns.count - 1] = last
            } else {
                turns.append(SpeakerTurn(start: segment.start, end: segment.end, speaker: speaker))
            }
            if !segment.embedding.isEmpty {
                let weighted = vDSP.multiply(Float(segment.end - segment.start), segment.embedding)
                sums[speaker] = sums[speaker].map { vDSP.add($0, weighted) } ?? weighted
            }
        }
        // Also with a single voice: it is not told apart from others, but it can be recognized.
        return Diarization(turns: turns, voicePrints: sums.compactMapValues(VoicePrint.normalized))
    }

    // MARK: - Models

    /// Loads the models from the downloaded folder only. Mirrors FluidAudio's own loader
    /// (`OfflineDiarizerModels.load`), which would download missing or damaged files.
    package func verifyDownload() throws {
        _ = try Self.loadModels(from: store)
    }

    static func loadModels(from store: NeuralModelStore) throws -> OfflineDiarizerModels {
        guard let folder = store.folder(for: .speakers) else { throw NeuralModelError.notInstalled(.speakers) }
        let start = Date()
        func load(_ file: String, units: MLComputeUnits) throws -> MLModel {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            return try MLModel(contentsOf: folder.appending(path: file), configuration: configuration)
        }
        let names = ModelNames.OfflineDiarizer.self
        return OfflineDiarizerModels(
            segmentationModel: try load(names.segmentationFile, units: .all),
            // The filter bank is fastest on the CPU.
            fbankModel: try load(names.fbankFile, units: .cpuOnly),
            embeddingModel: try load(names.embeddingFile, units: .all),
            pldaRhoModel: try load(names.pldaRhoFile, units: .all),
            pldaPsi: try pldaPsi(at: folder.appending(path: names.pldaParameters)),
            compilationDuration: Date().timeIntervalSince(start)
        )
    }

    /// The PLDA eigenvalues ("psi").
    static func pldaPsi(at url: URL) throws -> [Double] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let parameters = try decoder.decode(PLDAParameters.self, from: Data(contentsOf: url))
        guard let encoded = parameters.tensors["psi"]?.dataBase64,
              let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              data.count >= MemoryLayout<Float>.size
        else {
            throw NeuralModelError.notInstalled(.speakers)
        }
        var floats = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return floats.map(Double.init)
    }
}

/// `plda-parameters.json`: named tensors, each a base64 float32 array.
private struct PLDAParameters: Decodable {
    /// `data_base64` in the file (snake case).
    struct Tensor: Decodable {
        let dataBase64: String
    }

    let tensors: [String: Tensor]
}

/// Voice prints: L2-normalized speaker embeddings.
enum VoicePrint {
    static func normalized(_ vector: [Float]) -> [Float]? {
        let length = sqrt(vDSP.sumOfSquares(vector))
        guard length > 0, length.isFinite else { return nil }
        return vDSP.divide(vector, length)
    }

    /// Cosine similarity of two voice prints (-1…1; same person ≈ 0.5 and above).
    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        return vDSP.dot(a, b)
    }
}
