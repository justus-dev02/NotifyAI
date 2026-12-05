//
//  FloatingRecorderView.swift
//  NotifyAI
//

#if os(macOS)
import AppKit
import DesignSystem
import NotifyAIServices
import SwiftUI

/// Opens the recorder window that stays in front of other apps, so notes can be taken while
/// a meeting runs in another window.
struct FloatingRecorderButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Im Vordergrund", systemImage: "macwindow.on.rectangle") {
            FloatingRecorderWindow.show(using: openWindow)
        }
        .help("Öffnet ein Fenster, das über allen anderen Fenstern bleibt – zum Mitschreiben während der Aufnahme")
    }
}

enum FloatingRecorderWindow {
    @MainActor
    static func show(using openWindow: OpenWindowAction) {
        openWindow(id: SceneID.recorder)
        NSApplication.shared.activate()
    }
}

/// The running recording in a small window above all other windows: time, the live
/// transcript with the user's notes, the note field and the controls. The notes are those of
/// the recording screen; a note begun there can be finished here.
struct FloatingRecorderView: View {
    @Environment(RecordingController.self) private var recording
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.dismissWindow) private var dismissWindow
    @FocusState private var isWritingNote: Bool

    var body: some View {
        Group {
            if recording.isActive {
                content
            } else {
                ContentUnavailableView(
                    "Keine Aufnahme",
                    systemImage: "waveform",
                    description: Text("Dieses Fenster zeigt eine laufende Aufnahme. Starte sie in NotifyAI.")
                )
            }
        }
        .frame(minWidth: 320, minHeight: 360)
        .background(FloatingWindowConfigurator())
        .navigationTitle("Aufnahme")
        // The window belongs to one recording; it closes when the recording ends, however
        // it ended.
        .onChange(of: recording.isActive, initial: true) { _, isActive in
            if !isActive {
                dismissWindow(id: SceneID.recorder)
            }
        }
    }

    private var content: some View {
        VStack(spacing: Theme.Spacing.medium) {
            HStack {
                RecordingStatusPill()
                Spacer()
                RecordingElapsedTime()
                    .font(.system(size: 28, weight: .light, design: .rounded))
            }

            RecordingLevelMeter(source: .main)
                .frame(height: 28)

            if let message = recording.pauseReason?.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            LiveTranscriptPanel(isCompact: true)
                .frame(maxHeight: .infinity)

            LiveNoteComposer(isCompact: true, focus: $isWritingNote)

            if recording.phase == .finishing {
                ProgressView("Transkript wird abgeschlossen …")
                    .controlSize(.small)
            } else {
                RecordingControls(isCompact: true, onStop: stop)
                    .padding(.vertical, Theme.Spacing.small)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(Theme.Spacing.medium)
        // The window is for writing along: the field is ready when it opens.
        .onAppear { isWritingNote = true }
    }

    private func stop() {
        Task {
            if let noteID = await recording.stop() {
                // The recording screen of the main window has nothing left to show.
                navigation.isRecorderPresented = false
                navigation.selectedNoteID = noteID
            }
        }
    }
}

/// Lets the window appear above full-screen apps and on every desktop: a meeting is often
/// full screen in another Space, and the notes must be reachable there.
private struct FloatingWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            view?.window?.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
#endif
