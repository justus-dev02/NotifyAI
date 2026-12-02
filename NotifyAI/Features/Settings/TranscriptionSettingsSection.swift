//
//  TranscriptionSettingsSection.swift
//  NotifyAI
//

import NotifyAICore
import NotifyAIServices
import Speech
import SwiftUI

/// Engine, language and live transcription, plus the engine's assets (speech pack or Whisper models).
struct TranscriptionSettingsSection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var transcription = settings.transcription

        Section {
            Picker("Spracherkennung", selection: $transcription.engine) {
                ForEach(TranscriptionEngineKind.allCases) { engine in
                    Text(engine.displayName).tag(engine)
                }
            }
            Picker("Sprache", selection: $transcription.language) {
                ForEach(TranscriptionLanguage.all) { language in
                    Text(language.displayName).tag(language)
                }
            }
            Toggle("Live-Transkript während der Aufnahme", isOn: $transcription.liveTranscription)
            Toggle(isOn: $transcription.removesFillerWords) {
                SettingLabel(
                    "Füllwörter entfernen",
                    detail: "Entfernt „äh“, „ähm“ und ähnliche Laute aus neuen Transkripten. Bestehende Transkripte bereinigst du in der Notiz über „Mehr“."
                )
            }
            NavigationLink {
                VocabularySettingsView()
            } label: {
                LabeledContent("Eigenes Vokabular") {
                    Text(vocabularySummary(transcription.vocabulary.count))
                }
            }
        } header: {
            Text("Transkription")
        } footer: {
            Text(transcription.engine.summary)
        }

        switch transcription.engine {
        case .appleSpeech:
            Section("Apple Speech") {
                AppleSpeechAssetRow(language: transcription.language)
            }
        case .parakeet:
            Section {
                NeuralModelRow(model: .parakeet)
            } header: {
                Text("Parakeet-Modell")
            } footer: {
                Text("Das Modell wird einmalig von Hugging Face geladen und danach ausschließlich lokal ausgeführt. Deine Aufnahmen werden nie hochgeladen.")
            }
        case .whisper:
            Section {
                ForEach(WhisperModel.all) { model in
                    WhisperModelRow(model: model, isSelected: transcription.whisperModel == model) {
                        transcription.whisperModel = model
                    }
                }
            } header: {
                Text("Whisper-Modelle")
            } footer: {
                Text("Modelle werden einmalig von Hugging Face geladen und danach ausschließlich lokal ausgeführt. Deine Aufnahmen werden nie hochgeladen.")
            }
        }
    }
}

private func vocabularySummary(_ count: Int) -> String {
    switch count {
    case 0: String(localized: "Keine Begriffe")
    case 1: String(localized: "1 Begriff")
    default: String(localized: "\(count) Begriffe")
    }
}

/// Whether Apple Speech's language pack is installed, with a download button.
private struct AppleSpeechAssetRow: View {
    let language: TranscriptionLanguage
    @State private var model = SpeechPackInstallModel()

    var body: some View {
        content
            .task(id: language) {
                await model.refresh(for: language, using: AppleSpeechAssets())
            }
    }

    @ViewBuilder
    private var content: some View {
        if let installError = model.installError {
            Label(installError, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        }
        switch model.status {
        case .installed:
            LabeledContent("Sprachpaket") {
                Label("Installiert", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        case .supported:
            LabeledContent("Sprachpaket") {
                Button(model.isInstalling ? String(localized: "Wird geladen …") : String(localized: "Jetzt laden")) {
                    Task { await model.install(for: language, using: AppleSpeechAssets()) }
                }
                .disabled(model.isInstalling)
            }
        case .downloading:
            LabeledContent("Sprachpaket") {
                ProgressView().controlSize(.small)
            }
        case .unsupported:
            Label("\(language.displayName) wird von Apple Speech auf diesem Gerät nicht unterstützt.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case nil:
            ProgressView().controlSize(.small)
        @unknown default:
            EmptyView()
        }
    }
}
