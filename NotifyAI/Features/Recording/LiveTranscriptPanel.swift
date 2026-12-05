//
//  LiveTranscriptPanel.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIServices
import SwiftUI

/// The live transcript as flowing paragraphs, with the user's notes where they were written.
///
/// Words appear while they are spoken: the open paragraph ends in the recognizer's current
/// hypothesis, and each new word fades in. When the hypothesis becomes final it stays exactly
/// where it is (`LiveTranscriptLayout`), so nothing jumps.
///
/// Built for recordings of several hours: closed paragraphs are rows of a lazy stack that
/// never change, so only the visible rows are laid out. Only the last row (the open paragraph
/// with the hypothesis, several updates per second) re-renders. While the panel is not
/// visible it observes nothing at all.
struct LiveTranscriptPanel: View {
    @Environment(RecordingController.self) private var recording
    /// Shows only the most recent segments, for the compact menu bar panel.
    var recentSegmentLimit: Int?
    /// Smaller text, for the menu bar and the floating window.
    var isCompact = false
    @State private var isVisible = false

    var body: some View {
        ZStack {
            if isVisible {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .onScreenVisibilityChange { isVisible = $0 }
    }

    private var content: some View {
        let layout = self.layout
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: isCompact ? Theme.Spacing.small : Theme.Spacing.medium) {
                    switch recording.transcript.state {
                    case .off:
                        placeholder("Das Transkript wird nach der Aufnahme erstellt.")
                        notes(layout.items.notes + layout.trailingNotes)
                    case .preparing:
                        PreparingLine()
                        notes(layout.items.notes + layout.trailingNotes)
                    case .unavailable(let reason):
                        placeholder("Live-Transkript nicht verfügbar: \(reason) Das Transkript wird nach der Aufnahme erstellt.")
                        notes(layout.items.notes + layout.trailingNotes)
                    case .fellBehind:
                        Label(
                            "Die Spracherkennung kommt auf diesem Gerät nicht hinterher. Das Transkript wird nach der Aufnahme aus der Audiodatei erstellt.",
                            systemImage: "hourglass"
                        )
                        .font(.callout)
                        .foregroundStyle(.orange)
                        notes(layout.items.notes + layout.trailingNotes)
                    case .running:
                        ForEach(layout.items) { item in
                            switch item {
                            case .paragraph(_, let text):
                                ParagraphRow(text: text, isCompact: isCompact)
                            case .note(let note):
                                LiveNoteRow(note: note, isCompact: isCompact)
                            }
                        }
                        LiveRows(layout: layout, isCompact: isCompact, proxy: proxy, bottomID: bottomID)
                    }
                    Color.clear.frame(height: 1).id(bottomID)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(isCompact ? Theme.Spacing.medium : Theme.Spacing.large)
            }
            .scrollIndicators(.hidden)
            .onChange(of: layout.items.count, initial: true) {
                withAnimation(.smooth) { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
            .onChange(of: recording.liveNoteEntries.count) {
                withAnimation(.smooth) { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
        }
    }

    private let bottomID = "bottom"

    private var layout: LiveTranscriptLayout {
        let segments = recording.transcript.segments
        guard let recentSegmentLimit, segments.count > recentSegmentLimit else {
            return LiveTranscriptLayout(segments: segments, notes: recording.liveNoteEntries)
        }
        let first = segments.count - recentSegmentLimit
        // Notes of the hidden part are not shown in the compact panel.
        return LiveTranscriptLayout(
            segments: segments[first...],
            notes: recording.liveNoteEntries.filter { $0.anchor >= first },
            firstSegmentIndex: first
        )
    }

    @ViewBuilder
    private func notes(_ notes: [LiveNote]) -> some View {
        ForEach(notes) { note in
            LiveNoteRow(note: note, isCompact: isCompact)
        }
    }

    private func placeholder(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .font(.callout)
    }
}

private extension [LiveTranscriptLayout.Item] {
    var notes: [LiveNote] {
        compactMap { item in
            if case .note(let note) = item { note } else { nil }
        }
    }
}

/// The transcript's text style: easy to read for a long time, a little tighter when compact.
private struct TranscriptTextStyle: ViewModifier {
    let isCompact: Bool

    func body(content: Content) -> some View {
        content
            .font(isCompact ? .callout : .body)
            .lineSpacing(isCompact ? 2 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A closed paragraph. Equatable, so SwiftUI skips it when its text did not change.
private struct ParagraphRow: View, Equatable {
    let text: String
    let isCompact: Bool

    var body: some View {
        Text(text)
            .modifier(TranscriptTextStyle(isCompact: isCompact))
            .textSelection(.enabled)
    }
}

/// The end of the transcript: the open paragraph, the notes written after it and the text
/// that is being spoken. A separate view, so the frequent changes of the hypothesis re-render
/// only this part.
private struct LiveRows: View {
    @Environment(RecordingController.self) private var recording
    let layout: LiveTranscriptLayout
    let isCompact: Bool
    let proxy: ScrollViewProxy
    let bottomID: String

    var body: some View {
        let volatile = recording.transcript.volatileText
        let startsParagraph = layout.volatileStartsParagraph(at: recording.transcript.volatileStart)

        if layout.openParagraph.isEmpty, volatile.isEmpty, layout.trailingNotes.isEmpty, layout.items.isEmpty {
            WaitingLine(engine: recording.transcript.engineKind, reportsWordsWhileSpoken: recording.transcript.reportsWordsWhileSpoken)
        }
        if !layout.openParagraph.isEmpty {
            LiveText(finalized: layout.openParagraph, volatile: startsParagraph ? "" : volatile, isCompact: isCompact)
        }
        ForEach(layout.trailingNotes) { note in
            LiveNoteRow(note: note, isCompact: isCompact)
        }
        if startsParagraph, !volatile.isEmpty {
            LiveText(finalized: "", volatile: volatile, isCompact: isCompact)
                .transition(.opacity)
        }
        Color.clear
            .frame(height: 0)
            .onChange(of: volatile) {
                proxy.scrollTo(bottomID, anchor: .bottom)
            }
    }
}

/// Finalized text followed by the hypothesis, whose new words fade in.
///
/// The hypothesis changes several times per second, mostly by growing. The words it shares
/// with the previous hypothesis stay as they are; only the words after them are new and
/// appear with a short fade and rise (`FreshWordsRenderer`), like Apple's live transcripts.
private struct LiveText: View {
    let finalized: String
    let volatile: String
    let isCompact: Bool
    @State private var shown = HypothesisSplit()

    var body: some View {
        let separator = finalized.isEmpty || shown.stable.isEmpty && shown.fresh.isEmpty ? "" : " "
        Text("\(Text(verbatim: finalized + separator))\(Text(verbatim: shown.stable))\(Text(verbatim: shown.fresh).customAttribute(FreshWords()))")
            .modifier(TranscriptTextStyle(isCompact: isCompact))
            .keyframeAnimator(initialValue: 1.0, trigger: shown) { content, progress in
                content.textRenderer(FreshWordsRenderer(progress: progress))
            } keyframes: { _ in
                LinearKeyframe(0, duration: 0)
                CubicKeyframe(1, duration: 0.32)
            }
            .onChange(of: volatile, initial: true) { previous, current in
                shown = HypothesisSplit(previous: previous == current ? "" : shown.full, current: current)
            }
            .accessibilityLabel(Text(verbatim: finalized + separator + volatile))
    }
}

/// A hypothesis split into the words that were already shown and the words that are new.
struct HypothesisSplit: Equatable {
    var stable = ""
    var fresh = ""

    var full: String { stable + fresh }

    init() {}

    /// Compares word by word, so a recognizer that changes the last word replaces only it.
    init(previous: String, current: String) {
        let old = previous.split(separator: " ", omittingEmptySubsequences: false)
        let new = current.split(separator: " ", omittingEmptySubsequences: false)
        var shared = 0
        // A word the recognizer extended ("Bud" → "Budget") differs and counts as new.
        while shared < min(old.count, new.count), old[shared] == new[shared] {
            shared += 1
        }
        let stableWords = new.prefix(shared)
        stable = stableWords.joined(separator: " ")
        let freshWords = new.dropFirst(shared)
        if !freshWords.isEmpty {
            fresh = (stable.isEmpty ? "" : " ") + freshWords.joined(separator: " ")
        }
    }
}

/// Marks the words of a hypothesis that were not shown before.
private struct FreshWords: TextAttribute {}

/// Draws new words faded, slightly lowered and soft while `progress` goes from 0 to 1.
private struct FreshWordsRenderer: TextRenderer {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard run[FreshWords.self] != nil, progress < 1 else {
                    context.draw(run)
                    continue
                }
                var copy = context
                copy.opacity = progress
                copy.translateBy(x: 0, y: (1 - progress) * 4)
                copy.addFilter(.blur(radius: (1 - progress) * 2.5))
                copy.draw(run)
            }
        }
    }
}

/// Shown before the first words.
private struct WaitingLine: View {
    let engine: TranscriptionEngineKind
    let reportsWordsWhileSpoken: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "waveform")
                .symbolEffect(.variableColor.iterative, options: .repeating)
                .foregroundStyle(Theme.recording)
            if reportsWordsWhileSpoken {
                Text("Sprich los – der Text erscheint hier, während du sprichst.")
            } else {
                Text("Sprich los – \(engine.displayName) schreibt nach jeder Sprechpause mit.")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

private struct PreparingLine: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            ProgressView()
                .controlSize(.small)
            Text("Spracherkennung wird vorbereitet …")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}
