//
//  IntegrationSettingsView.swift
//  NotifyAI
//

import NotifyAIServices
import SwiftUI

/// Obsidian: notes saved to a folder of the vault.
struct IntegrationSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(IntegrationService.self) private var integrations
    @State private var isPickingFolder = false
    @State private var errorMessage: String?

    var body: some View {
        @Bindable var options = settings.integrations

        Form {
            obsidianSection
            Section {
                Toggle("Persönliche Daten entfernen", isOn: $options.redactsPersonalData)
            } header: {
                Text("Inhalt")
            } footer: {
                Text("Ersetzt E-Mail-Adressen, Telefonnummern und IBANs in den gesicherten Dateien.")
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): perform { try integrations.setObsidianFolder(folder) }
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .alert("Nicht gesichert", isPresented: Binding(presenting: $errorMessage)) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Obsidian

    @ViewBuilder
    private var obsidianSection: some View {
        @Bindable var options = settings.integrations
        Section {
            LabeledContent("Ordner") {
                Text(options.obsidianFolderName ?? String(localized: "Nicht gewählt"))
            }
            Button(options.obsidianBookmark == nil ? String(localized: "Ordner wählen …") : String(localized: "Anderen Ordner wählen …")) {
                isPickingFolder = true
            }
            if options.obsidianBookmark != nil {
                Toggle("Fertige Notizen automatisch sichern", isOn: $options.obsidianAutomatic)
                Button("Ordner entfernen", role: .destructive) { integrations.removeObsidianFolder() }
            }
        } header: {
            Text("Obsidian")
        } footer: {
            Text("Wähle einen Ordner in deinem Vault. Jede Notiz wird als Markdown-Datei mit Eigenschaften (Datum, Teilnehmende, Schlagwörter) gesichert; erneutes Sichern aktualisiert dieselbe Datei. Der Ordner bleibt auf deinem Gerät.")
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
