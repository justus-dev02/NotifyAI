//
//  NoteSummary.swift
//  NotifyAICore
//

import Foundation

/// The structured result of summarizing a note.
public struct NoteSummary: Codable, Hashable, Sendable {
    /// Which technique produced the summary. Shown in the UI so users know what to expect.
    public enum Source: String, Codable, Sendable {
        /// Apple's on-device foundation model (Apple Intelligence).
        case appleIntelligence
        /// Sentence extraction without a language model (fallback).
        case extractive
        /// A model the user downloaded, running on this device; its name is in `modelName`.
        case localModel

        /// Written by a language model rather than extracted.
        public var isGenerated: Bool { self != .extractive }
    }

    public var suggestedTitle: String?
    public var overview: String
    /// The course of the content: its parts in the order they came up, each with a short
    /// title and one sentence. What the summary shows below the overview.
    public var outline: [SummaryOutlineItem]
    /// Key points, decisions and open questions: written by earlier versions and by the
    /// extractive fallback. Not shown anymore; exports and search use them when a summary has
    /// no outline, and long texts are condensed into them on the way to the summary.
    public var keyPoints: [String]
    public var decisions: [String]
    public var openQuestions: [String]
    public var topics: [SummaryTopic]
    public var source: Source
    /// The downloaded model that wrote the summary ("Qwen3 4B"), if `source` is `.localModel`.
    public var modelName: String?
    /// Why the language model was not used, if `source` is `.extractive`.
    public var fallbackReason: String?
    public var createdAt: Date
    /// One to three keywords that identify the content; used for automatic titles and search.
    public var keywords: [String]
    /// Transcript position (seconds) that supports an outline item, a key point, decision or
    /// question, by item text.
    public var sourceTimes: [String: TimeInterval]
    /// Chapters of a long recording, empty for short ones.
    public var chapters: [SummaryChapter]
    /// What could only be processed with limitations, e.g. excerpts the language model
    /// refused or notes that had to be shortened. Shown below the summary, so nothing is
    /// left out silently.
    public var processingNotes: [String]
    /// The headings of the user's template with their points, in the template's order.
    public var templateSections: [SummaryTopic]
    /// The words of the text each key point, decision and open question rests on, by item
    /// text, as the summarizer quoted them. Used to check the summary against the text and to
    /// link items to the transcript. Saved with the summary, so the quotes remain after a
    /// relaunch, like those of the chapter digests (`ChapterDigest.evidence`).
    public var evidence: [String: String]

    public init(
        suggestedTitle: String? = nil,
        overview: String,
        outline: [SummaryOutlineItem] = [],
        keyPoints: [String] = [],
        decisions: [String] = [],
        openQuestions: [String] = [],
        topics: [SummaryTopic] = [],
        source: Source,
        modelName: String? = nil,
        fallbackReason: String? = nil,
        createdAt: Date = .now,
        keywords: [String] = [],
        sourceTimes: [String: TimeInterval] = [:],
        chapters: [SummaryChapter] = [],
        processingNotes: [String] = [],
        templateSections: [SummaryTopic] = [],
        evidence: [String: String] = [:]
    ) {
        self.evidence = evidence
        self.templateSections = templateSections
        self.chapters = chapters
        self.processingNotes = processingNotes
        self.keywords = keywords
        self.sourceTimes = sourceTimes
        self.suggestedTitle = suggestedTitle
        self.overview = overview
        self.outline = outline
        self.keyPoints = keyPoints
        self.decisions = decisions
        self.openQuestions = openQuestions
        self.topics = topics
        self.source = source
        self.modelName = modelName
        self.fallbackReason = fallbackReason
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case suggestedTitle, overview, outline, keyPoints, decisions, openQuestions, topics
        case source, modelName, fallbackReason, createdAt, keywords, sourceTimes, chapters, processingNotes, templateSections
        case evidence
    }

    /// Tasks of summaries saved by earlier versions are ignored: the app has no tasks anymore.
    /// Summaries saved before `outline`, `modelName`, `keywords`, `sourceTimes`, `chapters`, `processingNotes`,
    /// `templateSections` and `evidence` existed decode with empty values.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        suggestedTitle = try container.decodeIfPresent(String.self, forKey: .suggestedTitle)
        overview = try container.decode(String.self, forKey: .overview)
        outline = try container.decodeIfPresent([SummaryOutlineItem].self, forKey: .outline) ?? []
        keyPoints = try container.decode([String].self, forKey: .keyPoints)
        decisions = try container.decode([String].self, forKey: .decisions)
        openQuestions = try container.decode([String].self, forKey: .openQuestions)
        topics = try container.decode([SummaryTopic].self, forKey: .topics)
        source = try container.decode(Source.self, forKey: .source)
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName)
        fallbackReason = try container.decodeIfPresent(String.self, forKey: .fallbackReason)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
        sourceTimes = try container.decodeIfPresent([String: TimeInterval].self, forKey: .sourceTimes) ?? [:]
        chapters = try container.decodeIfPresent([SummaryChapter].self, forKey: .chapters) ?? []
        processingNotes = try container.decodeIfPresent([String].self, forKey: .processingNotes) ?? []
        templateSections = try container.decodeIfPresent([SummaryTopic].self, forKey: .templateSections) ?? []
        evidence = try container.decodeIfPresent([String: String].self, forKey: .evidence) ?? [:]
    }
}

extension NoteSummary {
    /// The outline as lines of text ("Title: sentence"), for exports, search and prompts.
    public var outlineLines: [String] {
        outline.map { item in
            item.text.isEmpty || item.text == item.title ? item.title : "\(item.title): \(item.text)"
        }
    }
}

public struct SummaryTopic: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var points: [String]

    public init(id: UUID = UUID(), title: String, points: [String]) {
        self.id = id
        self.title = title
        self.points = points
    }
}

/// One part of the course of a conversation or document: what it was about, in one sentence.
/// Its transcript position is in `NoteSummary.sourceTimes` under `text`.
public struct SummaryOutlineItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var text: String

    public init(id: UUID = UUID(), title: String, text: String) {
        self.id = id
        self.title = title
        self.text = text
    }
}
