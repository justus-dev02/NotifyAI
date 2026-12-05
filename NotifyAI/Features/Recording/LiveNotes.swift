//
//  LiveNotes.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIServices
import SwiftUI

/// The field for notes during a recording, below the live transcript.
///
/// One line that grows with the text, like a message field: type, press Return, and the note
/// appears in the transcript at the moment it was begun. The time is taken with the first
/// letter, because that is the moment the note is about; it shows next to the field while
/// typing. The text lives in the `RecordingController`, so the recording screen, the menu
/// bar and the floating window share one note in progress.
struct LiveNoteComposer: View {
    @Environment(RecordingController.self) private var recording
    var isCompact = false
    var focus: FocusState<Bool>.Binding

    var body: some View {
        @Bindable var recording = recording
        let canAdd = recording.canEditNotes && !recording.noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        HStack(alignment: .bottom, spacing: Theme.Spacing.small) {
            TextField("Notiz hinzufügen …", text: $recording.noteDraft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .font(isCompact ? .callout : .body)
                .focused(focus)
                .submitLabel(.done)
                .onSubmit(add)
                .onChange(of: recording.noteDraft) { _, text in
                    // Return adds the note; a line break never becomes part of it.
                    if text.contains(where: \.isNewline) {
                        add()
                    }
                }
                .padding(.vertical, isCompact ? 6 : Theme.Spacing.small)
                .accessibilityHint("Die Notiz bekommt den Zeitpunkt, an dem du zu schreiben beginnst.")

            if let time = recording.noteDraftTime {
                Text(TimeFormatting.timestamp(time))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.mint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.mint.opacity(0.15), in: Capsule())
                    .padding(.bottom, isCompact ? 7 : 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    .accessibilityLabel("Zeitpunkt \(TimeFormatting.timestamp(time))")
            }

            Button("Notiz hinzufügen", systemImage: "arrow.up.circle.fill", action: add)
                .labelStyle(.iconOnly)
                .font(isCompact ? .title3 : .title2)
                .foregroundStyle(canAdd ? Color.mint : Color.secondary)
                .buttonStyle(.plain)
                .disabled(!canAdd)
                .keyboardShortcut(.return, modifiers: [])
                .padding(.bottom, isCompact ? 3 : 4)
                .help("Notiz hinzufügen (↩)")
        }
        .padding(.leading, isCompact ? Theme.Spacing.medium : Theme.Spacing.large - 4)
        .padding(.trailing, isCompact ? 6 : Theme.Spacing.small)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: isCompact ? Theme.Radius.medium : Theme.Radius.large, style: .continuous))
        .animation(.snappy, value: recording.noteDraftTime)
        .disabled(!recording.canEditNotes)
        .background {
            // ⇧⌘N jumps to the field from anywhere in the window.
            Button("Notiz schreiben") { focus.wrappedValue = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func add() {
        withAnimation(.smooth) {
            recording.addLiveNote()
        }
    }
}

/// A note in the live transcript, where it was written. A long press or right click edits or
/// deletes it.
struct LiveNoteRow: View {
    @Environment(RecordingController.self) private var recording
    let note: LiveNote
    var isCompact = false
    @State private var isEditing = false
    @State private var editedText = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
            Image(systemName: "square.and.pencil")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.mint)
                .accessibilityHidden(true)
            Text(TimeFormatting.timestamp(note.time))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.mint)
            if isEditing {
                TextField("Notiz", text: $editedText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($isFieldFocused)
                    .onSubmit(commit)
                    .onChange(of: isFieldFocused) { _, focused in
                        if !focused { commit() }
                    }
                    .onChange(of: editedText) { _, text in
                        if text.contains(where: \.isNewline) { commit() }
                    }
            } else {
                Text(note.text)
                    .textSelection(.enabled)
            }
        }
        .font(isCompact ? .callout : .body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.vertical, isCompact ? 6 : Theme.Spacing.small)
        .background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .contextMenu {
            if recording.canEditNotes {
                Button("Bearbeiten", systemImage: "pencil", action: beginEditing)
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    withAnimation(.smooth) { recording.removeLiveNote(id: note.id) }
                }
            }
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Eigene Notiz bei \(TimeFormatting.timestamp(note.time)): \(note.text)")
    }

    private func beginEditing() {
        editedText = note.text
        isEditing = true
        isFieldFocused = true
    }

    private func commit() {
        guard isEditing else { return }
        isEditing = false
        withAnimation(.smooth) {
            recording.updateLiveNote(id: note.id, text: editedText)
        }
    }
}
