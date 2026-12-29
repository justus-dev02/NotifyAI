//
//  LanguageModelSettingsView.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIServices
import SwiftUI

/// The row in "Zusammenfassung" that leads to the choice of the language model.
struct LanguageModelSettingsLink: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LanguageModelManager.self) private var models

    var body: some View {
        NavigationLink {
            LanguageModelSettingsView()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent("Sprachmodell", value: models.provider.engine.displayName)
                if case .unavailable(let reason) = models.provider.availability(for: settings.transcription.language) {
                    Text("\(reason) Bis dahin entsteht eine einfache Zusammenfassung.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // The provider is not observable; the setting is, and it changes with the choice.
        .id(settings.analysis.languageModel)
    }
}

/// Apple Intelligence or a model downloaded from Hugging Face, for summaries and
/// "Notizen fragen".
struct LanguageModelSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LanguageModelManager.self) private var models

    var body: some View {
        Form {
            Section {
                appleIntelligenceRow
            } footer: {
                Text("Apples Modell ist im System enthalten und braucht keinen Download.")
            }

            Section {
                if !LocalLanguageModel.isSupportedOnThisSystem {
                    Text(LocalLanguageModel.unsupportedSystemReason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(LocalLanguageModel.catalogForThisDevice) { model in
                    LanguageModelRow(model: model)
                }
            } header: {
                Text("Von Hugging Face laden")
            } footer: {
                Text(localFooter)
            }
        }
        .formStyle(.grouped)
        .settingsPage("Sprachmodell")
        .task { await models.refresh() }
    }

    private var appleIntelligenceRow: some View {
        let isSelected = settings.analysis.languageModel == .appleIntelligence
        return Button {
            settings.analysis.languageModel = .appleIntelligence
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Intelligence").foregroundStyle(.primary)
                    switch LanguageModelAvailability.current(for: settings.transcription.language) {
                    case .available:
                        Text("Auf diesem Gerät verfügbar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .unavailable(let reason):
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var localFooter: String {
        #if os(iOS)
        String(localized: "Die Modelle laufen vollständig auf diesem Gerät, nach dem Download auch ohne Internet. Hugging Face wird nur für den Download kontaktiert. Ein geladenes Modell arbeitet nur, während NotifyAI geöffnet ist: iOS erlaubt im Hintergrund keine Grafikchip-Berechnungen. Zusammenfassungen warten dann, bis du die App wieder öffnest.")
        #else
        String(localized: "Die Modelle laufen vollständig auf diesem Mac, nach dem Download auch ohne Internet. Hugging Face wird nur für den Download kontaktiert. Größere Modelle schreiben genauer, brauchen aber mehr Arbeitsspeicher und Zeit.")
        #endif
    }
}

/// One model of the catalog: what it is, its size, and download, choice or deletion.
private struct LanguageModelRow: View {
    let model: LocalLanguageModel
    @Environment(AppSettings.self) private var settings
    @Environment(LanguageModelManager.self) private var models
    @State private var isConfirmingDelete = false
    @State private var deletion = AsyncActionModel()

    private var isSelected: Bool {
        settings.analysis.languageModel == .local(model.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Theme.Spacing.small) {
                Text(model.name).font(.body.weight(.semibold))
                if model.isRecommended {
                    Text("Empfohlen")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.15), in: Capsule())
                        .foregroundStyle(.tint)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                        .accessibilityLabel("Ausgewählt")
                }
            }
            Text(model.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(model.vendor) · \(TimeFormatting.byteCount(model.downloadSize)) · \(model.license)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: Theme.Spacing.small) {
                if let attribution = model.attribution {
                    Text(verbatim: attribution).foregroundStyle(.secondary)
                }
                if let url = model.licenseURL { Link("Lizenz öffnen", destination: url) }
                if let url = model.sourceURL { Link("Quelle öffnen", destination: url) }
            }
            .font(.caption2)
            // Each link reacts on its own, not the whole row.
            .buttonStyle(.borderless)
            stateView
        }
        .padding(.vertical, 2)
        .confirmationDialog("„\(model.name)“ löschen?", isPresented: $isConfirmingDelete) {
            Button("Löschen", role: .destructive) {
                Task { await deleteModel() }
            }
        } message: {
            if isSelected {
                Text("Zusammenfassungen entstehen danach wieder mit Apple Intelligence.")
            }
        }
        .alert("Modell nicht gelöscht", isPresented: Binding(presenting: $deletion.errorMessage)) {
            Button("OK") { deletion.errorMessage = nil }
        } message: {
            Text(deletion.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var stateView: some View {
        if !model.fitsThisDevice {
            Text("Braucht ein Gerät mit mindestens \(TimeFormatting.byteCount(model.requiredMemory)) Arbeitsspeicher.")
                .font(.caption)
                .foregroundStyle(.orange)
        } else if LocalLanguageModel.isSupportedOnThisSystem || models.isInstalled(model) {
            actions
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch models.state(for: model) {
        case .notInstalled:
            Button("Laden (\(TimeFormatting.byteCount(model.downloadSize)))") { models.download(model) }
                .controlSize(.small)
        case .downloading(let progress):
            HStack {
                ProgressView(value: progress)
                    .accessibilityLabel("Download von \(model.name)")
                Button("Abbrechen") { models.cancelDownload(of: model) }
                    .controlSize(.small)
            }
        case .preparing:
            ProgressView().controlSize(.small)
        case .installed:
            HStack {
                if isSelected {
                    Label("In Verwendung", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Button("Verwenden") { settings.analysis.languageModel = .local(model.id) }
                        .controlSize(.small)
                        .disabled(!LocalLanguageModel.isSupportedOnThisSystem)
                }
                Button("Löschen", role: .destructive) { isConfirmingDelete = true }
                    .controlSize(.small)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(message).font(.caption).foregroundStyle(.orange)
                Button("Erneut versuchen") { models.download(model) }
                    .controlSize(.small)
            }
        }
    }

    private func deleteModel() async {
        await deletion.run {
            try await models.delete(model)
            if isSelected {
                settings.analysis.languageModel = .appleIntelligence
            }
        }
    }
}
