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
    @State private var importModel = LibraryImportModel()

    var body: some View {
        @Bindable var navigation = navigation

        NoteList(filter: navigation.filter, label: navigation.labelFilter, searchText: navigation.searchText, selection: $navigation.selection)
            .navigationTitle(navigation.labelFilter.map { String(localized: "Label: \($0)") } ?? navigation.filter.title)
            .searchable(text: $navigation.searchText, prompt: "Titel, Label, Transkript, Zusammenfassung")
            .toolbar { toolbarContent }
            #if os(macOS)
            .safeAreaInset(edge: .bottom) { bottomBar }
            #else
            .searchToolbarBehavior(.minimize)
            #endif
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: DocumentImporter.supportedTypes
            ) { result in
                switch result {
                case .success(let url): importFile(at: url)
                case .failure(let error): importModel.report(error)
                }
            }
            .photosPicker(isPresented: $isPhotoPickerPresented, selection: $photoSelection, matching: .images)
            .onChange(of: photoSelection) { _, item in
                guard let item else { return }
                importPhoto(item)
            }
            .alert("Import fehlgeschlagen", isPresented: Binding(presenting: $importModel.errorMessage)) {
                Button("OK") { importModel.errorMessage = nil }
            } message: {
                Text(importModel.errorMessage ?? "")
            }
            .overlay {
                if importModel.isImporting {
                    ProgressView("Wird importiert …")
                        .padding(Theme.Spacing.large)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
                }
            }
    }

    // MARK: Toolbar

    /// The buttons of the library, above the list they work on. On the Mac, what adds notes
    /// sits together (record, then everything else that adds one) and the filter apart from it;
    /// the note's own buttons stay above the note. On iPhone the settings are at the top and
    /// recording, asking and searching at the bottom, within reach of the thumb.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) {
            Button("Einstellungen", systemImage: "gearshape") {
                navigation.isSettingsPresented = true
            }
        }
        ToolbarItemGroup {
            filterMenu
            addMenu
        }
        ToolbarItem(placement: .bottomBar) {
            askButton
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        if !recording.isActive {
            ToolbarItem(placement: .bottomBar) {
                recordButton
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
        }
        DefaultToolbarItem(kind: .search, placement: .bottomBar)
        #else
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Aufnahme", systemImage: "record.circle") {
                navigation.isRecorderPresented = true
            }
            .help("Neue Aufnahme starten (⇧⌘R)")
            .disabled(recording.isActive)
            addMenu
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            filterMenu
        }
        #endif
    }

    /// One checkable entry per filter. An inline picker in a toolbar menu would cost the
    /// menu its name and action for VoiceOver on the Mac. A filled symbol shows that a filter
    /// is active.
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

    #if os(macOS)
    /// Questions about the notes, below the list, as wide as the sidebar.
    private var bottomBar: some View {
        askButton
            .padding(.horizontal, Theme.Spacing.medium)
            .padding(.bottom, Theme.Spacing.medium)
    }
    #endif

    private var askButton: some View {
        Button {
            navigation.isChatPresented = true
        } label: {
            #if os(macOS)
            Label("Notizen fragen", systemImage: "bubble.left.and.text.bubble.right")
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            #else
            Label("Notizen fragen", systemImage: "bubble.left.and.text.bubble.right")
            #endif
        }
        #if os(macOS)
        .buttonStyle(.glass)
        .controlSize(.large)
        #endif
        .keyboardShortcut("k", modifiers: .command)
        .help("Fragen zu allen Notizen stellen (⌘K)")
    }

    #if os(iOS)
    private var recordButton: some View {
        Button {
            navigation.isRecorderPresented = true
        } label: {
            Label("Aufnahme", systemImage: "mic.fill")
                .labelStyle(.titleAndIcon)
                .font(.headline)
                .padding(.horizontal, Theme.Spacing.small)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.recording)
        .accessibilityLabel("Aufnahme starten")
    }
    #endif

    // MARK: Import

    private func importFile(at url: URL) {
        Task {
            select(await importModel.importFile(at: url, using: importer))
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        Task {
            await finishPhotoImport(of: item)
        }
    }

    private func finishPhotoImport(of item: PhotosPickerItem) async {
        let id = await importModel.importPhoto(loading: { try await item.loadTransferable(type: Data.self) }, using: importer)
        photoSelection = nil
        select(id)
    }

    private func select(_ noteID: UUID?) {
        if let noteID { navigation.selectedNoteID = noteID }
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
