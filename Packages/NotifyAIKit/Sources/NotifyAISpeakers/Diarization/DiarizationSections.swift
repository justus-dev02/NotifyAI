//
//  DiarizationSections.swift
//  NotifyAISpeakers
//

import Accelerate
import FluidAudio
import Foundation

/// Splits long recordings into sections that are diarized one after the other.
///
/// FluidAudio keeps the segmentation of every 10 s window (one window every 2 s, 589 frames,
/// several small arrays per frame) until the whole file is done, so its memory grows with the
/// length of the recording. On an iPhone that ended the app after a recording of almost five
/// hours. With sections only the longest section counts.
enum DiarizationSections {
    /// Recordings up to this length stay in one piece: one clustering over everything is the
    /// most reliable way to tell voices apart.
    static let maximumDuration: TimeInterval = 60 * 60

    /// Sections of equal length that cover all samples, each at most `maximumSamples` long.
    /// Equal, so that no short rest remains in which a voice says too little for a good print.
    static func ranges(sampleCount: Int, maximumSamples: Int) -> [Range<Int>] {
        guard sampleCount > 0, maximumSamples > 0 else { return [] }
        let count = (sampleCount + maximumSamples - 1) / maximumSamples
        return (0..<count).map { index in
            (index * sampleCount / count)..<((index + 1) * sampleCount / count)
        }
    }
}

/// A part of an audio source, with sample 0 at the start of the part.
struct SectionAudioSource: AudioSampleSource {
    let base: any AudioSampleSource
    let range: Range<Int>

    var sampleCount: Int { range.count }

    func copySamples(into destination: UnsafeMutablePointer<Float>, offset: Int, count: Int) throws {
        let start = max(0, offset)
        let available = min(count, range.count - start)
        guard available > 0 else { return }
        try base.copySamples(into: destination, offset: range.lowerBound + start, count: available)
    }
}

/// Gives the speakers of consecutive sections common IDs.
///
/// Every section numbers its speakers on its own. A speaker is the same person as one of an
/// earlier section if their voice prints are close enough, with the threshold of
/// `VoiceRecognition`. Pairs are assigned best first and one to one: two speakers that were
/// told apart within a section stay apart.
struct SectionVoices {
    typealias Segment = NeuralSpeakerDiarizer.DiarizedSegment

    /// Duration-weighted sum of the embeddings of each voice so far; the index is its ID.
    private var voices: [[Float]] = []
    private let threshold = VoiceRecognition().threshold

    /// The segments of the next section, moved by `offset` to the recording's timeline, with
    /// IDs that are valid across all sections.
    mutating func add(_ segments: [Segment], offset: TimeInterval) -> [Segment] {
        var sums: [String: [Float]] = [:]
        var order: [String] = []
        for segment in segments {
            if sums[segment.speakerID] == nil {
                order.append(segment.speakerID)
                sums[segment.speakerID] = []
            }
            guard segment.end > segment.start, !segment.embedding.isEmpty else { continue }
            let weighted = vDSP.multiply(Float(segment.end - segment.start), segment.embedding)
            sums[segment.speakerID] = Self.sum(sums[segment.speakerID] ?? [], weighted)
        }

        let ids = assign(sums, order: order)
        return segments.map { segment in
            Segment(
                speakerID: String(ids[segment.speakerID] ?? 0),
                start: segment.start + offset,
                end: segment.end + offset,
                embedding: segment.embedding
            )
        }
    }

    private mutating func assign(_ sums: [String: [Float]], order: [String]) -> [String: Int] {
        let known = voices.map(VoicePrint.normalized)
        var candidates: [(speaker: String, voice: Int, similarity: Float)] = []
        for speaker in order {
            guard let print = VoicePrint.normalized(sums[speaker] ?? []) else { continue }
            for (voice, knownPrint) in known.enumerated() {
                guard let knownPrint else { continue }
                let similarity = VoicePrint.similarity(print, knownPrint)
                if similarity >= threshold {
                    candidates.append((speaker, voice, similarity))
                }
            }
        }

        var ids: [String: Int] = [:]
        var usedVoices = Set<Int>()
        for candidate in candidates.sorted(by: { $0.similarity > $1.similarity })
        where ids[candidate.speaker] == nil && !usedVoices.contains(candidate.voice) {
            ids[candidate.speaker] = candidate.voice
            usedVoices.insert(candidate.voice)
        }
        for speaker in order {
            let sum = sums[speaker] ?? []
            if let voice = ids[speaker] {
                voices[voice] = Self.sum(voices[voice], sum)
            } else {
                ids[speaker] = voices.count
                voices.append(sum)
            }
        }
        return ids
    }

    private static func sum(_ lhs: [Float], _ rhs: [Float]) -> [Float] {
        guard lhs.count == rhs.count else { return lhs.isEmpty ? rhs : lhs }
        return vDSP.add(lhs, rhs)
    }
}
