//
//  LiveNotesPanel.swift
//  NotifyAI
//

import DesignSystem
import NotifyAIServices
import SwiftUI

/// The notes the user writes during a recording.
///
/// The text lives in the `RecordingController`, so the recording screen, the menu bar and the
/// floating window show and edit the same notes. They are saved into the note while the user
/// types and flow into the summary when the recording stops.
struct LiveNotesPanel: View {
    @Environment(RecordingController.self) private var recording

    var body: some View {
        @Bindable var recording = recording

        TextEditor(text: $recording.liveNotes)
            .scrollContentBackground(.hidden)
            .padding(Theme.Spacing.small)
            .overlay(alignment: .topLeading) {
                if recording.liveNotes.isEmpty {
                    Text("Eigene Notizen … Sie fließen in die Zusammenfassung ein und erscheinen als eigener Abschnitt.")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, Theme.Spacing.small + 5)
                        .padding(.vertical, Theme.Spacing.small + 8)
                        .allowsHitTesting(false)
                }
            }
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .disabled(!recording.canEditNotes)
            .opacity(recording.canEditNotes ? 1 : 0.6)
            .accessibilityLabel("Eigene Notizen")
    }
}
