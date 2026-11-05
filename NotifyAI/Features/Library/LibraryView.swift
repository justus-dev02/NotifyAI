//
//  LibraryView.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIPersistence
import NotifyAIServices
import PhotosUI
import SwiftData
import SwiftUI

/// The list of notes with search, filters and import.
struct LibraryView: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(RecordingController.self) private var recording
    @Environment(ImportService.self) private var importer

    @State private var isImporterPresented = false
    @State private var photoSelection: PhotosPickerItem?
    @State private var isPhotoPickerPresented = false
    @State private var importError: String?
    @State private var isImporting = false

    var body: some View {
        @Bindable var navigation = navigation

        NoteList(filter: navigation.filter, label: navigation.labelFilter, searchText: navigation.searchText, selection: $navigation.selection)
            .navigationTitle(navigation.labelFilter.map { String(localized: "Label: \($0)") } ?? navigation.filter.title)
            .searchable(text: $navigation.searchText, prompt: "Titel, Label, Transkript, Zusammenfassung")
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: DocumentImporter.supportedTypes
            ) { result in
                switch result {
                case .success(let url): importFile(at: url)
                case .failure(let error): importError = error.localizedDescription
                }
            }
            .photosPicker(isPresented: $isPhotoPickerPresented, selection: $photoSelection, matching: .images)
            .onChange(of: photoSelection) { _, item in
                guard let item else { return }
                importPhoto(item)
            }
            .alert("Import fehlgeschlagen", isPresented: Binding(presenting: $importError)) {
                Button("OK") { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .overlay {
                if isImporting {
                    ProgressView("Wird importiert …")
                        .padding(Theme.Spacing.large)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
                }
            }
    }

    // MARK: Toolbar

    /// The buttons of the library, ordered by how often they are used and what they do:
    /// first what starts something (record), then what shapes the list (filter), then what
    /// adds notes. On the Mac they follow the sidebar toggle at the left edge of the window.
    /// Asking questions lives at the bottom of the list, next to the notes it asks about.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) {
            Button("Einstellungen", systemImage: "gearshape") {
                navigation.isSettingsPresented = true
            }
        }
        ToolbarItem {
            filterMenu
        }
        ToolbarItem {
            addMenu
        }
        #else
        ToolbarItemGroup(placement: .navigation) {
            Button("Aufnahme", systemImage: "record.circle") {
                navigation.isRecorderPresented = true
            }
            .help("Neue Aufnahme starten (⇧⌘R)")
            .disabled(recording.isActive)
            filterMenu
            addMenu
        }
        #endif
    }

    /// One checkable entry per filter. An inline picker in a toolbar menu would cost the
    /// menu its name and action for VoiceOver on the Mac. The task overview's filter has
    /// a different name, as both are on screen together. A filled symbol shows that a
    /// filter is active.
    private var filterMenu: some View {
        Menu("Notizen filtern", systemImage: navigation.isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
            ForEach(LibraryFilter.allCases) { filter in
                Toggle(isOn: Binding(
                    get: { navigation.filter == filter },
                    set: { isOn in if isOn { navigation.filter = filter } }
                )) {
                    Label(filter.title, systemImage: filter.symbolName)
                }
            }
            LabelFilterOptions()
            if navigation.isFiltering {
                Divider()
                Button("Filter zurücksetzen", systemImage: "xmark.circle") {
                    navigation.resetFilters()
                }
            }
        }
        .help("Notizen filtern")
    }

    /// Everything that adds a note, apart from recording, in one place.
    private var addMenu: some View {
        Menu("Hinzufügen", systemImage: "plus") {
            Section {
                Button("Datei importieren …", systemImage: "doc.badge.plus") {
                    isImporterPresented = true
                }
                .keyboardShortcut("o", modifiers: .command)
                Button("Foto (Texterkennung) …", systemImage: "photo") {
                    isPhotoPickerPresented = true
                }
            }
            Section {
                Button("Mehrere Notizen zusammenfassen …", systemImage: NoteKind.collection.symbolName) {
                    navigation.collectionRequest = CollectionRequest(label: navigation.labelFilter)
                }
            }
        }
        .help("Audiodatei, PDF oder Foto importieren oder mehrere Notizen zusammenfassen")
    }

    // MARK: Bottom bar

    /// Questions about the notes at the left, below the list; on iPhone the record button
    /// sits in the middle.
    private var bottomBar: some View {
        ZStack {
            #if os(iOS)
            if !recording.isActive {
                recordButton
            }
            #endif
            HStack {
                askButton
                Spacer()
            }
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.bottom, Theme.Spacing.small)
    }

    private var askButton: some View {
        Button {
            navigation.isChatPresented = true
        } label: {
            #if os(macOS)
            Label("Notizen fragen", systemImage: "bubble.left.and.text.bubble.right")
            #else
            Label("Notizen fragen", systemImage: "bubble.left.and.text.bubble.right")
                .labelStyle(.iconOnly)
                .padding(Theme.Spacing.small)
            #endif
        }
        .buttonStyle(.glass)
        .keyboardShortcut("k", modifiers: .command)
        .help("Fragen zu allen Notizen stellen (⌘K)")
    }

    #if os(iOS)
    private var recordButton: some View {
        Button {
            navigation.isRecorderPresented = true
        } label: {
            Label("Aufnahme starten", systemImage: "mic.fill")
                .font(.headline)
                .padding(.horizontal, Theme.Spacing.large)
                .padding(.vertical, Theme.Spacing.small)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.recording)
        .controlSize(.large)
    }
    #endif

    // MARK: Import

    private func importFile(at url: URL) {
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                navigation.selectedNoteID = try await importer.importFile(at: url)
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        isImporting = true
        Task {
            defer {
                isImporting = false
                photoSelection = nil
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw ImportError.unreadableFile
                }
                navigation.selectedNoteID = try await importer.importImage(data: data)
            } catch {
                importError = error.localizedDescription
            }
        }
    }
}

/// The labels in the filter menu: one checkable entry per label, the same again to show all.
private struct LabelFilterOptions: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(NoteLabels.self) private var labels
    /// Refreshes the labels when notes change.
    @Query(filter: #Predicate<Note> { !$0.labelKeys.isEmpty }) private var labeledNotes: [Note]

    var body: some View {
        @Bindable var navigation = navigation
        let usages = labeledNotes.isEmpty ? [] : labels.all()
        if !usages.isEmpty {
            Section("Labels") {
                ForEach(usages) { usage in
                    Toggle(isOn: Binding(
                        get: { navigation.labelFilter.map(NoteLabel.key) == usage.id },
                        set: { isOn in navigation.labelFilter = isOn ? usage.name : nil }
                    )) {
                        Label("\(usage.name) (\(usage.noteCount))", systemImage: "tag")
                    }
                }
            }
        }
    }
}
