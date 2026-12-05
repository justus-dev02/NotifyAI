//
//  ExportDocument.swift
//  NotifyAIExport
//

import Foundation
import NotifyAICore
import NotifyAISupport

/// A note as a structured document: the single description of what an export contains.
///
/// Markdown, PDF, Word, Notion and the Obsidian folder all render this document, so every
/// format has the same sections in the same order with the same texts. Personal data is
/// redacted here, once, when the options ask for it.
public struct ExportDocument: Equatable, Sendable {
    public struct Chapter: Equatable, Sendable {
        package let title: String
        /// "00:00–10:00"
        package let range: String
        package let overview: String
    }

    public struct MarkedPassage: Equatable, Sendable {
        package let time: String
        /// `nil` when nothing was said at that moment.
        package let text: String?
    }

    public struct Line: Equatable, Sendable {
        package let time: String
        package let speaker: String?
        package let text: String
    }

    public enum Block: Equatable, Sendable {
        /// Level 1: a section ("Überblick"); level 2: a part of a section (a topic).
        case heading(String, level: Int)
        case paragraph(String)
        case bullets([String])
        case chapters([Chapter])
        case markedPassages([MarkedPassage])
        case transcript([Line])
    }

    public let title: String
    /// Date, duration, audio source and participants.
    public let metadata: [String]
    public let blocks: [Block]

    package init(title: String, metadata: [String], blocks: [Block]) {
        self.title = title
        self.metadata = metadata
        self.blocks = blocks
    }

    public init(note: MarkdownExporter.NoteSnapshot, options: MarkdownExporter.Options = .init()) {
        var blocks: [Block] = []
        if let summary = note.summary {
            blocks += Self.summaryBlocks(summary)
        }
        if !note.sources.isEmpty {
            blocks += [.heading(String(localized: "Zusammengefasste Notizen", bundle: .module), level: 1), .bullets(note.sources)]
        }
        // Notes written during the recording keep their moment: "12:34 – Budget prüfen".
        let userNotes = UserNotes.entries(of: note.userNotes).map(Self.userNoteLine)
        if !userNotes.isEmpty {
            blocks += [.heading(String(localized: "Eigene Notizen", bundle: .module), level: 1), .bullets(userNotes)]
        }
        blocks += Self.markerBlocks(of: note)
        if options.includesTranscript {
            blocks += Self.textBlocks(of: note)
        }
        let document = Self(title: note.title, metadata: Self.metadata(of: note), blocks: blocks)
        self = options.redactsPersonalData ? document.redacted() : document
    }

    // MARK: - Sections

    /// One of the user's notes: with its moment in the recording, and marked when it was
    /// added afterwards, so readers can tell it from what was said.
    static func userNoteLine(_ entry: UserNotes.Entry) -> String {
        var line = entry.time.map { "\(TimeFormatting.timestamp($0)) – \(entry.text)" } ?? entry.text
        if let addedAt = entry.addedAt {
            let day = addedAt.formatted(date: .abbreviated, time: .omitted)
            line = String(localized: "Nachträglich (\(day)): \(line)", bundle: .module)
        }
        return line
    }

    private static func metadata(of note: MarkdownExporter.NoteSnapshot) -> [String] {
        var metadata = [note.createdAt.formatted(date: .long, time: .shortened)]
        if note.duration > 0 {
            metadata.append(TimeFormatting.duration(note.duration))
        }
        if let audioSource = note.audioSource {
            metadata.append(audioSource)
        }
        if !note.participants.isEmpty {
            metadata.append(String(localized: "Teilnehmende: \(note.participants.joined(separator: ", "))", bundle: .module))
        }
        if !note.labels.isEmpty {
            metadata.append(String(localized: "Labels: \(note.labels.joined(separator: ", "))", bundle: .module))
        }
        return metadata
    }

    private static func summaryBlocks(_ summary: NoteSummary) -> [Block] {
        var blocks: [Block] = [.heading(String(localized: "Überblick", bundle: .module), level: 1), .paragraph(summary.overview)]
        if !summary.chapters.isEmpty {
            blocks.append(.heading(String(localized: "Kapitel", bundle: .module), level: 1))
            blocks.append(.chapters(summary.chapters.map { chapter in
                Chapter(
                    title: chapter.title,
                    range: "\(TimeFormatting.timestamp(chapter.start))–\(TimeFormatting.timestamp(chapter.end))",
                    overview: chapter.overview
                )
            }))
        }
        blocks += list(String(localized: "Verlauf", bundle: .module), summary.outlineLines)
        // Summaries of earlier versions have lists instead of an outline.
        blocks += list(String(localized: "Kernpunkte", bundle: .module), summary.keyPoints)
        for section in summary.templateSections {
            blocks += list(section.title, section.points)
        }
        blocks += list(String(localized: "Entscheidungen", bundle: .module), summary.decisions)
        blocks += list(String(localized: "Offene Fragen", bundle: .module), summary.openQuestions)
        if !summary.topics.isEmpty {
            blocks.append(.heading(String(localized: "Themen", bundle: .module), level: 1))
            for topic in summary.topics {
                blocks.append(.heading(topic.title, level: 2))
                blocks.append(.bullets(topic.points))
            }
        }
        return blocks
    }

    private static func markerBlocks(of note: MarkdownExporter.NoteSnapshot) -> [Block] {
        guard !note.markers.isEmpty else { return [] }
        let passages = note.markers.map { marker in
            let text = Transcript.text(in: marker.highlightRange(duration: note.duration), of: note.segments)
            return MarkedPassage(time: TimeFormatting.timestamp(marker.time), text: text.isEmpty ? nil : text)
        }
        return [.heading(String(localized: "Markierte Stellen", bundle: .module), level: 1), .markedPassages(passages)]
    }

    private static func textBlocks(of note: MarkdownExporter.NoteSnapshot) -> [Block] {
        if !note.segments.isEmpty {
            let lines = note.segments.map { Line(time: TimeFormatting.timestamp($0.start), speaker: $0.speaker, text: $0.text) }
            return [.heading(String(localized: "Transkript", bundle: .module), level: 1), .transcript(lines)]
        }
        guard !note.bodyText.isEmpty else { return [] }
        return [.heading(String(localized: "Text", bundle: .module), level: 1), .paragraph(note.bodyText)]
    }

    private static func list(_ title: String, _ items: [String]) -> [Block] {
        items.isEmpty ? [] : [.heading(title, level: 1), .bullets(items)]
    }

    // MARK: - Redaction

    /// Every text with e-mail addresses, phone numbers and IBANs replaced.
    func redacted() -> Self {
        let redact = Redactor.redact
        return Self(
            title: redact(title),
            metadata: metadata.map(redact),
            blocks: blocks.map { block in
                switch block {
                case .heading(let text, let level): .heading(redact(text), level: level)
                case .paragraph(let text): .paragraph(redact(text))
                case .bullets(let items): .bullets(items.map(redact))
                case .chapters(let chapters):
                    .chapters(chapters.map { Chapter(title: redact($0.title), range: $0.range, overview: redact($0.overview)) })
                case .markedPassages(let passages):
                    .markedPassages(passages.map { MarkedPassage(time: $0.time, text: $0.text.map(redact)) })
                case .transcript(let lines):
                    .transcript(lines.map { Line(time: $0.time, speaker: $0.speaker.map(redact), text: redact($0.text)) })
                }
            }
        )
    }
}
