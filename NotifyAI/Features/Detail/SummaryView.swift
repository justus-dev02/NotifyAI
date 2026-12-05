//
//  SummaryView.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIPersistence
import NotifyAIServices
import SwiftUI

/// The summary of a note: the overview, the user's notes, the course of the content (its
/// outline, or the chapters of a long recording), the template's headings and the marked
/// passages.
struct SummaryView: View {
    let note: Note
    /// The decoded transcript, cached by `NoteDetailModel`.
    let segments: [TranscriptSegment]
    /// Jumps to a position in the transcript (marked passage or source of a summary item).
    let onOpenTime: (TimeInterval) -> Void

    @Environment(ProcessingCoordinator.self) private var processing

    var body: some View {
        if let summary = note.summary {
            VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                if let editedAt = note.transcriptEditedAt, editedAt > summary.createdAt {
                    OutdatedSummaryBanner(note: note)
                }
                overview(summary)

                // Always there: notes can be added to a finished note at any time.
                UserNotesSection(note: note, onOpenTime: onOpenTime)

                let course = courseEntries(of: summary)
                if !course.isEmpty {
                    ContentSection(title: "Verlauf", systemImage: "point.topleft.down.to.point.bottomright.curvepath", tint: .indigo) {
                        CourseTimeline(entries: course, onOpen: onOpenTime)
                    }
                } else if summary.hasEarlierSections {
                    EarlierSummaryHint(note: note)
                }

                ForEach(summary.templateSections.filter { !$0.points.isEmpty }) { section in
                    ContentSection(title: LocalizedStringKey(section.title), systemImage: "text.badge.star", tint: .teal) {
                        SourcedBulletList(items: section.points, tint: .teal, sourceTimes: summary.sourceTimes, onOpen: onOpenTime)
                    }
                }

                if !note.markers.isEmpty {
                    ContentSection(title: "Markierte Stellen", systemImage: "star.fill", tint: Theme.marker) {
                        markedPassages
                    }
                }

                footer(summary)
            }
        } else if note.status.isProcessing || note.status == .recording {
            ContentUnavailableView(
                "Zusammenfassung folgt",
                systemImage: "sparkles",
                description: Text("Sobald das Transkript fertig ist, wird die Zusammenfassung erstellt.")
            )
        } else {
            ContentUnavailableView {
                Label("Keine Zusammenfassung", systemImage: "sparkles")
            } description: {
                Text("Für diese Notiz wurde noch keine Zusammenfassung erstellt.")
            } actions: {
                Button("Zusammenfassen") {
                    processing.enqueue(.resummarize(note.id))
                }
                .disabled(!note.hasText)
            }
        }
    }

    /// The chapters of a long recording, else the outline.
    private func courseEntries(of summary: NoteSummary) -> [CourseTimeline.Entry] {
        if !summary.chapters.isEmpty {
            return summary.chapters.map { chapter in
                // The source jump subtracts the highlight padding; chapters start exactly.
                CourseTimeline.Entry(
                    id: chapter.id,
                    title: chapter.title,
                    text: chapter.overview,
                    time: chapter.start + Marker.highlightPadding,
                    label: "\(TimeFormatting.timestamp(chapter.start))–\(TimeFormatting.timestamp(chapter.end))"
                )
            }
        }
        return summary.outline.map { item in
            let time = summary.sourceTimes[item.text]
            return CourseTimeline.Entry(
                id: item.id,
                title: item.title,
                text: item.text == item.title ? "" : item.text,
                time: time,
                label: time.map(TimeFormatting.timestamp)
            )
        }
    }

    private func overview(_ summary: NoteSummary) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text("Überblick")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(summary.overview)
                .font(.title3)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !summary.keywords.isEmpty {
                FlowLayout(spacing: Theme.Spacing.xSmall) {
                    ForEach(summary.keywords, id: \.self) { keyword in
                        Tag(text: keyword, systemImage: "tag")
                    }
                }
                .padding(.top, Theme.Spacing.xSmall)
            }
        }
    }

    private var markedPassages: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            ForEach(note.markers) { marker in
                Button {
                    onOpenTime(marker.time)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.medium) {
                        Text(TimeFormatting.timestamp(marker.time))
                            .font(.callout.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Theme.marker)
                        Text(passage(for: marker))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                        Spacer(minLength: 0)
                        Image(systemName: "play.circle")
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Spielt die markierte Stelle ab")
            }
        }
    }

    private func passage(for marker: Marker) -> String {
        let text = Transcript.text(in: marker.highlightRange(duration: note.duration), of: segments)
        return text.isEmpty ? String(localized: "Keine Sprache an dieser Stelle") : String(localized: "„\(text)“")
    }

    private func footer(_ summary: NoteSummary) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            switch summary.source {
            case .appleIntelligence:
                Label("Erstellt mit Apple Intelligence auf diesem Gerät. Prüfe wichtige Details im Transkript.", systemImage: "apple.intelligence")
            case .localModel:
                let model = summary.modelName ?? String(localized: "einem geladenen Sprachmodell")
                Label("Erstellt mit \(model) auf diesem Gerät. Prüfe wichtige Details im Transkript.", systemImage: "cpu")
            case .extractive:
                Label("Einfache Zusammenfassung aus den wichtigsten Sätzen.", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            // Also shown for Apple Intelligence: a long recording whose chapters could not
            // be combined by the model says so here.
            if let reason = summary.fallbackReason {
                Text(reason)
            }
            ForEach(summary.processingNotes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// The course of the content as a timeline: a dot per part on a line, its title, one sentence
/// and, where it is known, its position in the recording. Tapping a part plays it.
private struct CourseTimeline: View {
    struct Entry: Identifiable {
        let id: UUID
        let title: String
        let text: String
        let time: TimeInterval?
        /// "12:34" or "12:34–15:00".
        let label: String?
    }

    let entries: [Entry]
    let onOpen: (TimeInterval) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                row(entry, isLast: index == entries.count - 1)
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: Entry, isLast: Bool) -> some View {
        let content = HStack(alignment: .top, spacing: Theme.Spacing.medium) {
            rail(isLast: isLast)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
                    Text(entry.title)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: Theme.Spacing.small)
                    if let label = entry.label {
                        Label(label, systemImage: "play.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tint)
                            .imageScale(.small)
                    }
                }
                if !entry.text.isEmpty {
                    Text(entry.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, isLast ? 0 : Theme.Spacing.large)
        }
        .contentShape(Rectangle())

        if let time = entry.time {
            Button { onOpen(time) } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Spielt diese Stelle ab")
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }

    /// The dot of a part and the line down to the next one.
    private func rail(isLast: Bool) -> some View {
        VStack(spacing: 0) {
            Circle()
                .strokeBorder(.indigo, lineWidth: 2)
                .background(Circle().fill(.indigo.opacity(0.18)))
                .frame(width: 11, height: 11)
                .padding(.top, 4)
            if !isLast {
                Rectangle()
                    .fill(.indigo.opacity(0.25))
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
                    .padding(.top, 3)
            }
        }
        .frame(width: 11)
        .accessibilityHidden(true)
    }
}

/// A bullet list whose items link to the transcript position that supports them.
private struct SourcedBulletList: View {
    let items: [String]
    var tint: Color = .secondary
    let sourceTimes: [String: TimeInterval]
    let onOpen: (TimeInterval) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(tint)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    Text(item)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let time = sourceTimes[item] {
                        SourceTimeButton(time: time) { onOpen(time) }
                    }
                }
            }
        }
    }
}

/// "▶ 12:34": plays the transcript position a summary item is based on.
private struct SourceTimeButton: View {
    let time: TimeInterval
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(TimeFormatting.timestamp(time), systemImage: "play.circle")
                .font(.caption.monospacedDigit())
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.borderless)
        .help("Stelle im Transkript anhören")
        .accessibilityLabel("Quelle bei \(TimeFormatting.timestamp(time)) anhören")
    }
}

/// A summary of an earlier version: key points and lists instead of a course.
private struct EarlierSummaryHint: View {
    let note: Note
    @Environment(ProcessingCoordinator.self) private var processing

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.medium) {
            Image(systemName: "sparkles")
                .foregroundStyle(.indigo)
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("Diese Zusammenfassung stammt aus einer früheren Version. Neu zusammengefasst zeigt sie den Verlauf des Gesprächs.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Neu zusammenfassen", systemImage: "sparkles") {
                    processing.enqueue(.resummarize(note.id))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(note.status.isProcessing || !note.hasText)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.medium)
        .background(.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }
}

private extension NoteSummary {
    /// Whether the summary has the lists earlier versions showed.
    var hasEarlierSections: Bool {
        !keyPoints.isEmpty || !decisions.isEmpty || !openQuestions.isEmpty || !topics.isEmpty
    }
}

/// The transcript was corrected after the summary was made.
private struct OutdatedSummaryBanner: View {
    let note: Note
    @Environment(ProcessingCoordinator.self) private var processing

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.medium) {
            Image(systemName: "pencil.and.list.clipboard")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("Das Transkript wurde nach dieser Zusammenfassung korrigiert.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Neu zusammenfassen", systemImage: "sparkles") {
                    processing.enqueue(.resummarize(note.id))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(note.status.isProcessing)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.medium)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }
}
