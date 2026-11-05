//
//  UserNotesSection.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIPersistence
import NotifyAIServices
import SwiftUI

/// The notes the user wrote themselves, usually while recording, as a section of their own.
/// The summary takes them into account; here they stay in the user's words.
struct UserNotesSection: View {
    let note: Note
    @State private var isEditing = false

    var body: some View {
        ContentSection(title: "Eigene Notizen", systemImage: "square.and.pencil", tint: .mint) {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                ForEach(Array(UserNotes.lines(of: note.userNotes).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .textSelection(.enabled)
        }
        .overlay(alignment: .topTrailing) {
            if note.status != .recording {
                Button("Bearbeiten", systemImage: "pencil") {
                    isEditing = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(Theme.Spacing.large)
                .help("Eigene Notizen bearbeiten")
            }
        }
        .sheet(isPresented: $isEditing) {
            UserNotesEditor(note: note)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Edits the notes of a note. Saving can also summarize again, so the change shows up in the
/// summary.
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
