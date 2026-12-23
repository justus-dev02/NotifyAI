//
//  QualityLevels.swift
//  NotifyAITests
//
//  The levels QualityEvaluationTests hold the on-device analysis to.
//

import Foundation

/// The levels the analysis reaches today (docs/Quality.md). Raise them when it improves;
/// lowering one needs a reason in the commit.
enum QualityLevels {
    // Search on SearchEvaluationCorpus.json, without Apple Intelligence's query expansion.
    /// Measured 0.96 (coverage alone, no meaning vectors).
    static let fullTextRecallAt1 = 0.9
    /// Measured 0.25: a question no note answers still shares a rare word with some note.
    static let fullTextFalseHits = 0.25
    /// Measured 0.96 with meaning vectors.
    static let lexicalRecallAt1 = 0.9
    /// Measured 0.46 / 0.58 / 0.52 for questions in other words (full text alone: 0.23 / 0.29 / 0.27).
    static let paraphraseRecallAt1 = 0.4
    static let paraphraseRecallAt3 = 0.5
    static let paraphraseMRR = 0.45
    /// Measured 0.125 (one of eight questions). Only eight such questions: one more is allowed.
    static let falseHits = 0.25
    /// Measured 0.4 without translation (two of five; before moving languages into one frame: 0).
    static let crosslingualRecallAt1 = 0.4
    /// Measured 0.56 / 0.24 with languages moved into one frame; 0.44 / 0.20 before (previous relative score with sentence embeddings: 0.22 / 0.13).
    static let relatedRecallAt3 = 0.5
    static let relatedPrecision = 0.22
    // The search as the app ships it: its own embedding model (`CoreMLSentenceEmbedder.bundled`).
    // The levels above hold for Apple's vectors, which only other scripts still use.
    /// Measured 1.0.
    static let shippedLexicalRecallAt1 = 0.95
    /// Measured 0.67 / 0.77 / 0.72.
    static let shippedParaphraseRecallAt1 = 0.62
    static let shippedParaphraseRecallAt3 = 0.72
    static let shippedParaphraseMRR = 0.67
    /// Measured 0.8 (four of five) without translation.
    static let shippedCrosslingualRecallAt1 = 0.6
    /// Measured 0 of eight; one is allowed.
    static let shippedFalseHits = 0.125
    /// Measured 0.94; precision 0.23 (`relatedPrecision`).
    static let shippedRelatedRecallAt3 = 0.83
    /// Answer grounding (`AnswerGroundingTests`, 12 faithful and 12 invented answers written by hand).
    /// Measured 11 of 12 invented answers found, 0 of 12 faithful answers flagged. The missed one swaps a
    /// weekday and a recipient and reuses every other word: the check compares words, not meaning.
    static let groundingDetection = 0.83
    static let groundingFalseFlags = 0.09
    /// Measured 0.059 on the synthesized conversation.
    static let diarizationErrorRate = 0.1
    static let questionAccuracy = 1.0
    /// Measured 6.7 s; a sentence lasts 20 s.
    static let chapterBoundaryError: TimeInterval = 30
}
