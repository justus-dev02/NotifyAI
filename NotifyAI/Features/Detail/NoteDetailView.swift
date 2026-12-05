//
//  NoteDetailView.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIPersistence
import NotifyAIServices
import SwiftData
import SwiftUI

/// Loads the note for an identifier. `@Query` keeps the view in sync while the note is
/// being processed in the background.
struct NoteDetailContainer: View {
    @Query private var notes: [Note]

    init(noteID: UUID) {
        _notes = Query(filter: NoteQueries.note(id: noteID))
    }

    var body: some View {
        if let note = notes.first {
            NoteDetailView(note: note)
        } else {
            ContentUnavailableView("Notiz nicht gefunden", systemImage: "questionmark.folder")
        }
    }
}

struct NoteDetailView: View {
    private enum Tab: Hashable {
        case summary, transcript
    }

    let note: Note
    @Environment(NoteLibrary.self) private var library
    @Environment(AudioSessionController.self) private var audioSession
    @Environment(ProcessingCoordinator.self) private var processing
    @Environment(AppNavigation.self) private var navigation
    @Environment(TranscriptEditor.self) private var editor
    @Environment(UserNotices.self) private var notices

    @State private var model: NoteDetailModel?
    @State private var tab: Tab = .summary
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @State private var deletion: NoteDeletion?
    @State private var isConfirmingRetranscription = false
    @State private var isCorrecting = false
    @State private var isReplacing = false
    /// The file the user is saving, while the save panel is open.
    @State private var fileToSave: ExportFileDocument?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                    NoteHeader(note: note)

                    if note.status != .ready {
                        ProcessingBanner(note: note, activity: processing.activities[note.id])
                    }

                    Picker("Ansicht", selection: $tab) {
                        Text("Zusammenfassung").tag(Tab.summary)
                        Text(secondTabTitle).tag(Tab.transcript)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    switch tab {
                    case .summary:
                        if note.summary == nil, note.hasUserNotes || note.status != .recording {
                            // Before the summary exists, the notes are already there and can
                            // be added to.
                            UserNotesSection(note: note) { time in
                                tab = .transcript
                                model?.play(from: time)
                            }
                        }
                        SummaryView(note: note, segments: model?.segments ?? []) { time in
                            tab = .transcript
                            model?.play(from: max(0, time - Marker.highlightPadding))
                        }
                        if note.status == .ready {
                            RelatedNotesSection(noteID: note.id)
                        }
                    case .transcript:
                        if note.kind == .collection {
                            CollectionSourcesView(note: note)
                        } else if let model {
                            TranscriptView(note: note, model: model, scrollProxy: proxy, isCorrecting: $isCorrecting)
                        }
                    }
                }
                .padding(Theme.Spacing.large)
                .frame(maxWidth: Theme.readableWidth)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let model, model.player.isLoaded {
                PlaybackBar(model: model, onAddMarker: addMarkerAtPlayback)
                    .padding(.horizontal, Theme.Spacing.medium)
                    .padding(.bottom, Theme.Spacing.small)
            }
        }
        .navigationTitle(note.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbarContent }
        .task(id: updateKey) {
            if model == nil {
                model = NoteDetailModel(audioSession: audioSession)
            }
            await model?.update(from: note, audioURL: library.audioURL(for: note))
            applyTranscriptFocus()
        }
        .onChange(of: navigation.transcriptFocus) {
            applyTranscriptFocus()
        }
        .onDisappear {
            model?.stop()
        }
        .onScreenVisibilityChange { visible in
            // Playback may continue in the background; the position is published only while visible.
            model?.player.setDisplayed(visible)
        }
        .alert("Notiz umbenennen", isPresented: $isRenaming) {
            TextField("Titel", text: $draftTitle)
            Button("Abbrechen", role: .cancel) {}
            Button("Sichern") { rename() }
        }
        .fileExporter(
            isPresented: Binding(get: { fileToSave != nil }, set: { if !$0 { fileToSave = nil } }),
            document: fileToSave,
            contentType: fileToSave?.contentType ?? .markdownText,
            defaultFilename: fileToSave?.fileName
        ) { _ in
            fileToSave = nil
        }
        .confirmationDialog("Neu transkribieren?", isPresented: $isConfirmingRetranscription, titleVisibility: .visible) {
            Button("Neu transkribieren", role: .destructive) {
                processing.enqueue(.retranscribe(note.id))
            }
        } message: {
            Text("Du hast dieses Transkript korrigiert. Beim neuen Transkribieren gehen deine Korrekturen und benannten Sprecher verloren; gemerkte Stimmen werden wieder erkannt.")
        }
        .noteDeletionConfirmation(for: note, request: $deletion, onDeleteNote: delete)
        .sheet(isPresented: $isReplacing) {
            TranscriptReplaceSheet(note: note)
        }
    }

    private var secondTabTitle: String {
        switch note.kind {
        case .recording, .audioImport: String(localized: "Transkript")
        case .document, .image: String(localized: "Text")
        case .collection: String(localized: "Notizen")
        }
    }

    /// Changes whenever the model needs to re-read the note.
    private var updateKey: String {
        "\(note.statusRawValue)|\(note.contentRevision)|\(note.markersData?.count ?? -1)|\(note.audioFileName ?? "")"
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem {
            Button(
                note.isFavorite ? String(localized: "Aus Favoriten entfernen") : String(localized: "Zu Favoriten"),
                systemImage: note.isFavorite ? "star.fill" : "star"
            ) {
                library.setFavorite(!note.isFavorite, for: note)
            }
        }
        ToolbarItem {
            ShareMenu(note: note, segments: model?.segments ?? []) { file in
                fileToSave = ExportFileDocument(file: file)
            }
        }
        ToolbarItem {
            moreMenu
        }
    }

    /// The note's actions, grouped by what they work on: the note itself, its summary, its
    /// text and, apart at the end, deleting.
    private var moreMenu: some View {
        Menu("Mehr", systemImage: "ellipsis.circle") {
            Section("Notiz") {
                Button("Umbenennen …", systemImage: "pencil") {
                    draftTitle = note.title
                    isRenaming = true
                }
                // A collection's text is what it was made from, not something to copy.
                if note.kind != .collection {
                    Button("Text kopieren", systemImage: "doc.on.doc") {
                        Clipboard.copy(note.bodyText)
                    }
                    .disabled(!note.hasText)
                }
            }
            Section("Zusammenfassung") {
                Button("Neu zusammenfassen", systemImage: "sparkles") {
                    processing.enqueue(.resummarize(note.id))
                }
                .disabled(note.status.isProcessing || !note.hasText)
                ResummarizeWithTemplateMenu(note: note)
            }
            if note.kind != .collection {
                Section(note.kind.hasAudio ? String(localized: "Transkript") : String(localized: "Text")) {
                    Button(note.kind.hasAudio ? String(localized: "Transkript korrigieren") : String(localized: "Text bearbeiten"), systemImage: "pencil") {
                        tab = .transcript
                        isCorrecting = true
                    }
                    .disabled(!note.isEditable || (note.kind.hasAudio ? !note.hasTranscript : !note.hasText))
                    Button("Suchen und ersetzen …", systemImage: "text.magnifyingglass") {
                        isReplacing = true
                    }
                    .disabled(!note.isEditable || !note.hasText)
                    if note.kind.hasAudio {
                        Button("Füllwörter entfernen", systemImage: "text.badge.minus") {
                            removeFillerWords()
                        }
                        .disabled(!note.hasTranscript || !note.isEditable)
                        retranscribeButton
                    }
                }
            }
            Section {
                NoteDeletionMenu(note: note, request: $deletion)
            }
        }
    }

    private var retranscribeButton: some View {
        Button("Neu transkribieren", systemImage: "waveform") {
            if note.transcriptEditedAt != nil {
                isConfirmingRetranscription = true
            } else {
                processing.enqueue(.retranscribe(note.id))
            }
        }
        .disabled(note.status.isProcessing || note.status == .recording || !note.hasAudioFile)
    }

    // MARK: Actions

    private func addMarkerAtPlayback() {
        guard let model else { return }
        library.addMarker(model.markerAtPlaybackPosition(), to: note)
    }

    private func rename() {
        // The search index follows the store's saves on its own.
        library.rename(note, to: draftTitle)
    }

    /// Shows the transcript position requested from elsewhere (e.g. a source in the chat).
    private func applyTranscriptFocus() {
        guard let focus = navigation.transcriptFocus, focus.noteID == note.id, let model else { return }
        navigation.transcriptFocus = nil
        tab = .transcript
        model.play(from: max(0, focus.time - 1))
    }

    private func removeFillerWords() {
        Task { await notices.attempt(String(localized: "Nicht geändert"), removeFillers) }
    }

    private func removeFillers() async throws {
        if try await !editor.removeFillerWords(in: note) {
            notices.post(UserNotice(title: String(localized: "Keine Füllwörter"), message: String(localized: "Das Transkript enthält keine Füllwörter wie „äh“ oder „ähm“.")))
        }
    }

    private func delete() {
        model?.stop()
        navigation.selectedNoteID = nil
        library.delete(note)
    }
}

// MARK: - Header

private struct NoteHeader: View {
    let note: Note
    @Environment(SummaryTemplates.self) private var templates

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            HStack(alignment: .top, spacing: Theme.Spacing.medium) {
                NoteKindIcon(kind: note.kind, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    // Long titles and large Dynamic Type sizes wrap instead of being cut off.
                    Text(note.title)
                        .font(.title2.bold())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(note.createdAt.formatted(date: .complete, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Facts about the note as one quiet line; chips only for what can be tapped or
            // what the note is about (template, people, labels).
            Text(facts.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            FlowLayout(spacing: Theme.Spacing.small) {
                // The template: choosing another one summarizes the note again.
                Menu {
                    TemplateChoiceButtons(note: note)
                } label: {
                    if let template = templates.template(for: note) {
                        Tag(text: template.name, systemImage: template.symbolName, showsMenuIndicator: true)
                    } else {
                        Tag(text: note.focus.title, systemImage: note.focus.symbolName, showsMenuIndicator: true)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(note.status.isProcessing || !note.hasText)
                .help("Vorlage wechseln und neu zusammenfassen")
                ForEach(note.participants, id: \.self) { name in
                    Tag(text: name, systemImage: "person")
                }
            }

            NoteLabelsRow(note: note)
        }
    }

    private var facts: [String] {
        var facts: [String] = []
        if note.duration > 0 { facts.append(TimeFormatting.duration(note.duration)) }
        facts.append(note.language.displayName)
        if let source = note.audioSourceDescription { facts.append(source) }
        if let engine = note.transcriptionEngine { facts.append(engine.displayName) }
        if note.audioRemovedAt != nil { facts.append(String(localized: "Aufnahme gelöscht")) }
        if !note.markers.isEmpty { facts.append(String(localized: "\(note.markers.count) markiert")) }
        if note.kind == .collection { facts.append(String(localized: "Aus \(note.sourceNoteIDs.count) Notizen")) }
        return facts
    }
}

// MARK: - Processing

private struct ProcessingBanner: View {
    let note: Note
    let activity: ProcessingCoordinator.Activity?
    @Environment(ProcessingCoordinator.self) private var processing

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.medium) {
            Image(systemName: status.symbolName)
                .font(.title3)
                .foregroundStyle(status.tint)
                .symbolEffect(.pulse, isActive: status.isProcessing)

            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text(status.displayName)
                    .font(.headline)
                if status.isProcessing {
                    if let progress = activity?.progress {
                        ProgressView(value: progress)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                    Text("Du kannst die App weiter nutzen. Die Verarbeitung läuft lokal auf diesem Gerät.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if status == .failed {
                    Text(note.statusMessage ?? String(localized: "Unbekannter Fehler."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Erneut versuchen", systemImage: "arrow.clockwise") {
                        processing.enqueue(.process(note.id))
                    }
                    .buttonStyle(.bordered)
                } else if status == .recording {
                    Text("Die Aufnahme läuft noch.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.large)
        .background(status.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    private var status: NoteStatus { activity?.stage ?? note.status }
}
