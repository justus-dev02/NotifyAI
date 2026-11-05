//
//  SentencePieceTokenizer.swift
//  NotifyAISupport
//

import Foundation

/// Splits text into the tokens of a SentencePiece unigram model, as Hugging Face's
/// `tokenizers` does for XLM-RoBERTa and multilingual-e5.
///
/// 1. Normalization: Unicode compatibility composition (NFKC), whitespace collapsed.
/// 2. Every space becomes "▁", and the text starts with one.
/// 3. The segmentation with the highest sum of piece scores (Viterbi). A character no piece
///    covers becomes the unknown token; consecutive unknown characters become one.
///
/// The model's own normalizer is a precompiled character map that is NFKC for the Latin
/// scripts the app embeds; on the evaluation and training corpora the ids are identical to
/// those of `tokenizers` (`SentencePieceTokenizerParityTests`).
package struct SentencePieceTokenizer: Sendable {
    package struct SpecialTokens: Codable, Sendable {
        package let unknownID: Int32
        package let beginID: Int32
        package let endID: Int32
        package let paddingID: Int32
    }

    private let ids: [String: Int32]
    private let scores: [Float]
    private let longestPiece: Int
    private let unknownScore: Float
    package let special: SpecialTokens

    /// Reads `vocabulary.bin` (ml/convert_coreml.py): UInt32 count, then per piece Float32
    /// score, UInt16 byte length and the UTF-8 bytes, little endian, in id order.
    package init(vocabulary data: Data, special: SpecialTokens) throws {
        var reader = ByteReader(data: data)
        let count = Int(try reader.read(UInt32.self))
        var ids: [String: Int32] = [:]
        ids.reserveCapacity(count)
        var scores: [Float] = []
        scores.reserveCapacity(count)
        var longest = 1
        for id in 0..<count {
            let score = Float(bitPattern: try reader.read(UInt32.self))
            let length = Int(try reader.read(UInt16.self))
            guard let piece = String(bytes: try reader.bytes(length), encoding: .utf8) else { throw TokenizerError.invalidVocabulary }
            scores.append(score)
            // The first id of a piece wins, as in `tokenizers`.
            if ids[piece] == nil {
                ids[piece] = Int32(id)
            }
            longest = max(longest, piece.unicodeScalars.count)
        }
        self.ids = ids
        self.scores = scores
        longestPiece = longest
        unknownScore = (scores.min() ?? 0) - 10
        self.special = special
    }

    package enum TokenizerError: Error {
        case invalidVocabulary
    }

    /// The ids of `text` between the begin and end tokens, at most `maximumLength` in total.
    package func encode(_ text: String, maximumLength: Int) -> [Int32] {
        let pieces = tokenize(text)
        return [special.beginID] + pieces.prefix(max(0, maximumLength - 2)) + [special.endID]
    }

    /// The ids of `text` without special tokens.
    package func tokenize(_ text: String) -> [Int32] {
        let normalized = Self.normalize(text)
        guard !normalized.isEmpty else { return [] }
        let scalars = Array(("\u{2581}" + normalized.replacingOccurrences(of: " ", with: "\u{2581}")).unicodeScalars)
        return viterbi(scalars)
    }

    static func normalize(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// The best segmentation: `best[end]` is the highest score of any segmentation of the
    /// first `end` characters, `start[end]` where its last piece begins.
    private func viterbi(_ scalars: [Unicode.Scalar]) -> [Int32] {
        let count = scalars.count
        var best = [Float](repeating: -.infinity, count: count + 1)
        var start = [Int](repeating: 0, count: count + 1)
        var piece = [Int32](repeating: special.unknownID, count: count + 1)
        best[0] = 0
        var text = String.UnicodeScalarView()
        for end in 1...count {
            for begin in max(0, end - longestPiece)..<end where best[begin] > -.infinity {
                text.removeAll(keepingCapacity: true)
                text.append(contentsOf: scalars[begin..<end])
                guard let id = ids[String(text)] else { continue }
                let score = best[begin] + scores[Int(id)]
                if score > best[end] {
                    best[end] = score
                    start[end] = begin
                    piece[end] = id
                }
            }
            // No piece ends here: the last character alone becomes the unknown token.
            if best[end] == -.infinity {
                best[end] = best[end - 1] + unknownScore
                start[end] = end - 1
                piece[end] = special.unknownID
            }
        }
        var result: [Int32] = []
        var end = count
        while end > 0 {
            let id = piece[end]
            // Consecutive unknown characters are one unknown token.
            if !(id == special.unknownID && result.last == special.unknownID) {
                result.append(id)
            }
            end = start[end]
        }
        return result.reversed()
    }
}

/// Reads little-endian values from data.
private struct ByteReader {
    let data: Data
    var offset = 0

    mutating func read<T: FixedWidthInteger>(_: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset + size <= data.count else { throw SentencePieceTokenizer.TokenizerError.invalidVocabulary }
        var value: T = 0
        for index in 0..<size {
            value |= T(data[data.startIndex + offset + index]) << (8 * index)
        }
        offset += size
        return value
    }

    mutating func bytes(_ count: Int) throws -> Data {
        guard offset + count <= data.count else { throw SentencePieceTokenizer.TokenizerError.invalidVocabulary }
        let start = data.startIndex + offset
        offset += count
        return data[start..<(start + count)]
    }
}
