//
//  SearchSettingsSection.swift
//  NotifyAI
//

import NotifyAIServices
import SwiftUI

/// The model behind "Notizen fragen" and related notes: whether it is installed, with a
/// download button where it is not. The app ships the model for languages in Latin script;
/// other scripts use a system download, never loaded without the user.
struct SearchSettingsSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(KnowledgeIndexService.self) private var knowledge
    @State private var model = EmbeddingModelInstallModel()

    private var languageCode: String { settings.transcription.language.languageCode }

    var body: some View {
        Section {
            if let installError = model.installError {
                Label(installError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            switch model.status {
            case .installed:
                LabeledContent("Suche nach Bedeutung") {
                    Label("Installiert", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            case .downloadable:
                LabeledContent("Suche nach Bedeutung") {
                    Button(model.isInstalling ? String(localized: "Wird geladen …") : String(localized: "Jetzt laden")) {
                        Task { await model.install(for: languageCode, using: knowledge) }
                    }
                    .disabled(model.isInstalling)
                }
            case .unsupported:
                Label("Für \(settings.transcription.language.displayName) sucht NotifyAI nur nach Wörtern.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            case nil:
                ProgressView().controlSize(.small)
            }
        } header: {
            Text("Suche")
        } footer: {
            if model.status == .downloadable {
                Text("Findet Notizen auch, wenn die Frage andere Worte benutzt. Wird einmalig von Apple geladen und läuft danach offline auf diesem Gerät.")
            } else if model.status == .installed {
                Text("Findet Notizen auch, wenn die Frage andere Worte benutzt. Läuft offline auf diesem Gerät.")
            }
        }
        .task(id: languageCode) {
            model.refresh(for: languageCode, using: knowledge)
        }
    }
}
