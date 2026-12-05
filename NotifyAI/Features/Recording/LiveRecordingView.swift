//
//  LiveRecordingView.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIServices
import SwiftUI

/// The running recording: time, levels, live transcript with the user's notes, the note
/// field and the controls.
///
/// While the user writes a note on the iPhone, the keyboard takes half the screen: the time
/// moves into a small line at the top, and the levels and controls step aside until the
/// keyboard is gone, so the transcript stays readable next to the note being written.
struct LiveRecordingView: View {
    @Environment(RecordingController.self) private var recording
    let onFinish: (UUID) -> Void
    @State private var isConfirmingDiscard = false
    @FocusState private var isWritingNote: Bool

    var body: some View {
        VStack(spacing: isCondensed ? Theme.Spacing.medium : Theme.Spacing.large) {
            if isCondensed {
                HStack {
                    RecordingStatusPill()
                    Spacer()
                    RecordingElapsedTime()
                        .font(.system(.title3, design: .rounded, weight: .medium))
                }
                .padding(.horizontal, Theme.Spacing.large)
                .padding(.top, Theme.Spacing.small)
                .transition(.opacity)
            } else {
                VStack(spacing: Theme.Spacing.small) {
                    RecordingStatusPill()
                    RecordingElapsedTime()
                        .font(.system(size: 56, weight: .light, design: .rounded))
                        .animation(.default, value: recording.meter.elapsedSeconds)
                }
                .padding(.top, Theme.Spacing.large)
                .transition(.opacity)

                RecordingLevelMeter(source: .main)
                    .frame(height: 72)
                    .padding(.horizontal, Theme.Spacing.large)
                    .transition(.opacity)
            }

            #if os(macOS)
            SystemAudioStatus()
                .padding(.horizontal, Theme.Spacing.large)
            #endif

            if let message = recording.pauseReason?.message {
                Label(message, systemImage: "phone.arrow.down.left")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
            }

            LiveTranscriptPanel()
                .frame(maxHeight: .infinity)
                .padding(.horizontal, Theme.Spacing.large)

            LiveNoteComposer(focus: $isWritingNote)
                .padding(.horizontal, Theme.Spacing.large)

            if recording.phase == .finishing {
                ProgressView("Transkript wird abgeschlossen …")
                    .padding(.bottom, Theme.Spacing.xLarge)
            } else if !isCondensed {
                RecordingControls(onStop: stop)
                    .padding(.bottom, Theme.Spacing.large)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.bottom, isCondensed ? Theme.Spacing.small : 0)
        .animation(.smooth(duration: 0.3), value: isCondensed)
        .frame(maxWidth: Theme.readableWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle(recording.draft.title.isEmpty ? String(localized: "Aufnahme") : recording.draft.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .primaryAction) {
                FloatingRecorderButton()
            }
            #endif
            #if os(iOS)
            if isWritingNote {
                ToolbarItem(placement: .keyboard) {
                    HStack {
                        Button("Wichtig", systemImage: recording.lastMarker == nil ? "star" : "star.fill") {
                            recording.addMarker()
                        }
                        .tint(Theme.marker)
                        Spacer()
                        Button("Fertig") { isWritingNote = false }
                            .fontWeight(.semibold)
                    }
                }
            }
            #endif
            ToolbarItem(placement: .destructiveAction) {
                Button("Verwerfen", systemImage: "trash", role: .destructive) {
                    isConfirmingDiscard = true
                }
                .disabled(recording.phase == .finishing)
            }
        }
        .confirmationDialog("Aufnahme verwerfen?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
            Button("Verwerfen", role: .destructive) {
                Task { await recording.discard() }
            }
        } message: {
            Text("Die Aufnahme wird gelöscht und nicht gespeichert.")
        }
        .sensoryFeedback(.impact, trigger: recording.markers.count)
        .sensoryFeedback(.success, trigger: recording.liveNoteEntries.count) { old, new in new > old }
    }

    /// The header and controls step aside while a note is written on the iPhone. The Mac has
    /// room for everything.
    private var isCondensed: Bool {
        #if os(iOS)
        isWritingNote
        #else
        false
        #endif
    }

    private func stop() {
        Task {
            if let noteID = await recording.stop() {
                onFinish(noteID)
            }
        }
    }
}
