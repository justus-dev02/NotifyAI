//
//  UserNotesSection.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIPersistence
import NotifyAIServices
import SwiftUI

/// The notes the user wrote themselves, as a section of their own. The summary takes them into
/// account; here they stay in the user's words.
///
/// Notes written during the recording show their moment; a tap on it plays the recording from
/// there. Below them, notes can be added at any time afterwards. Those are set apart: a tinted
/// card with the day they were added, so they are never mistaken for what was said.
struct UserNotesSection: View {
    let note: Note
    /// Opens the transcript at a time; `nil` where there is nothing to play.
    let onOpenTime: ((TimeInterval) -> Void)?
    @Environment(NoteLibrary.self) private var library
    @Environment(ProcessingCoordinator.self) private var processing
    @State private var isEditingAll = false
    /// Set when a note was added here, until the summary is made again.
    @State private var addedSinceSummary = false
    @State private var addedCount = 0

    private var canEdit: Bool { note.status != .recording }

    var body: some View {
        let entries = Array(UserNotes.entries(of: note.userNotes).enumerated())
        let during = entries.filter { !$0.element.isAddedLater }
        let later = entries.filter(\.element.isAddedLater)

        ContentSection(title: "Eigene Notizen", systemImage: "square.and.pencil", tint: .mint) {
            VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
                if !during.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        ForEach(during, id: \.offset) { _, entry in
                            UserNoteRow(entry: entry, onOpenTime: note.kind.hasAudio ? onOpenTime : nil, canEdit: canEdit, note: note)
                        }
                    }
                }

                if !later.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        if !during.isEmpty {
                            Label("Nachträglich ergänzt", systemImage: "clock.arrow.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, Theme.Spacing.small)
                        }
                        ForEach(later, id: \.offset) { _, entry in
                            UserNoteRow(entry: entry, onOpenTime: nil, canEdit: canEdit, note: note)
                        }
                    }
                }

                if entries.isEmpty {
                    Text("Halte fest, was dir später noch einfällt. Nachträgliche Notizen bleiben vom Gesagten getrennt.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if canEdit {
                    LaterNoteComposer(onAdd: add)
                }

                if showsResummarize(later: later.map(\.element)) {
                    Button("In die Zusammenfassung übernehmen", systemImage: "sparkles") {
                        addedSinceSummary = false
                        processing.enqueue(.resummarize(note.id))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.mint)
                    .disabled(note.status.isProcessing)
                    .transition(.opacity)
                }
            }
            .animation(.smooth, value: note.userNotes)
        }
        .overlay(alignment: .topTrailing) {
            if canEdit, !entries.isEmpty {
                Button("Alle bearbeiten", systemImage: "pencil") {
                    isEditingAll = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(Theme.Spacing.large)
                .help("Alle eigenen Notizen als Text bearbeiten")
            }
        }
        .sheet(isPresented: $isEditingAll) {
            UserNotesEditor(note: note)
        }
        .sensoryFeedback(.success, trigger: addedCount)
        .accessibilityElement(children: .contain)
    }

    private func add(_ text: String) {
        guard library.addUserNote(text, to: note) else { return }
        addedSinceSummary = note.summary != nil
        addedCount += 1
    }

    /// Whether a note was added after the summary was made, so the summary does not know it.
    /// Added notes are stored to the minute; one added in the summary's own minute is caught
    /// by `addedSinceSummary`.
    private func showsResummarize(later: [UserNotes.Entry]) -> Bool {
        guard let summary = note.summary else { return false }
        if addedSinceSummary { return true }
        let summarizedMinute = Calendar.current.dateInterval(of: .minute, for: summary.createdAt)?.end ?? summary.createdAt
        return later.contains { ($0.addedAt ?? .distantPast) >= summarizedMinute }
    }
}

/// One note. A note written while recording shows its moment; one added afterwards sits on a
/// tinted card with the day it was added. A long press or right click edits or deletes it.
private struct UserNoteRow: View {
    let entry: UserNotes.Entry
    let onOpenTime: ((TimeInterval) -> Void)?
    let canEdit: Bool
    let note: Note
    @Environment(NoteLibrary.self) private var library
    @State private var isEditing = false
    @State private var editedText = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        Group {
            if let addedAt = entry.addedAt {
                VStack(alignment: .leading, spacing: 4) {
                    Label {
                        Text("Nachträglich · \(addedAt.formatted(.dateTime.day().month(.abbreviated).year().hour().minute()))")
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                    text
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.medium)
                .padding(.vertical, Theme.Spacing.small)
                .background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                        .strokeBorder(.mint.opacity(0.35), lineWidth: 1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Nachträgliche Notiz vom \(addedAt.formatted(date: .long, time: .shortened)): \(entry.text)")
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
                    if let time = entry.time {
                        timeButton(time)
                    }
                    text
                }
            }
        }
        .contextMenu {
            if canEdit {
                Button("Bearbeiten", systemImage: "pencil", action: beginEditing)
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    withAnimation(.smooth) { _ = library.removeUserNote(entry, from: note) }
                }
            }
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity))
    }

    @ViewBuilder private var text: some View {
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
            Text(entry.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func timeButton(_ time: TimeInterval) -> some View {
        if let onOpenTime {
            Button {
                onOpenTime(time)
            } label: {
                timeLabel(time)
            }
            .buttonStyle(.plain)
            .help("Ab dieser Stelle abspielen")
            .accessibilityLabel("Ab \(TimeFormatting.timestamp(time)) abspielen")
        } else {
            timeLabel(time)
        }
    }

    private func timeLabel(_ time: TimeInterval) -> some View {
        Text(TimeFormatting.timestamp(time))
            .font(.callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(.mint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.mint.opacity(0.12), in: Capsule())
    }

    private func beginEditing() {
        editedText = entry.text
        isEditing = true
        isFieldFocused = true
    }

    private func commit() {
        guard isEditing else { return }
        isEditing = false
        withAnimation(.smooth) {
            _ = library.updateUserNote(entry, text: editedText, in: note)
        }
    }
}

/// The field for a note added afterwards: one line that grows with the text, like the field
/// during the recording. Return adds the note.
private struct LaterNoteComposer: View {
    let onAdd: (String) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var canAdd: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.small) {
            TextField("Notiz ergänzen …", text: $text, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit(add)
                .onChange(of: text) { _, newText in
                    // Return adds the note; a line break never becomes part of it.
                    if newText.contains(where: \.isNewline) { add() }
                }
                .padding(.vertical, Theme.Spacing.small)
                .accessibilityHint("Die Notiz wird mit Datum gespeichert und als nachträglich markiert.")

            Button("Notiz hinzufügen", systemImage: "arrow.up.circle.fill", action: add)
                .labelStyle(.iconOnly)
                .font(.title2)
                .foregroundStyle(canAdd ? Color.mint : Color.secondary)
                .buttonStyle(.plain)
                .disabled(!canAdd)
                .padding(.bottom, 4)
                .help("Notiz hinzufügen (↩)")
        }
        .padding(.leading, Theme.Spacing.medium)
        .padding(.trailing, Theme.Spacing.small)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }

    private func add() {
        let note = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        text = ""
        guard !note.isEmpty else { return }
        withAnimation(.smooth) { onAdd(note) }
    }
}

/// Edits all notes of a note as text. Saving can also summarize again, so the change shows up
/// in the summary.
private struct UserNotesEditor: View {
    let note: Note
    @Environment(NoteLibrary.self) private var library
    @Environment(ProcessingCoordinator.self) private var processing
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .padding(Theme.Spacing.small)
                .navigationTitle("Eigene Notizen")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Sichern") { save(summarizeAgain: false) }
                    }
                    if note.summary != nil {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Sichern und neu zusammenfassen") { save(summarizeAgain: true) }
                        }
                    }
                }
        }
        .onAppear { text = note.userNotes }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 320)
        #endif
    }

    private func save(summarizeAgain: Bool) {
        if library.setUserNotes(text, for: note), summarizeAgain {
            processing.enqueue(.resummarize(note.id))
        }
        dismiss()
    }
}
