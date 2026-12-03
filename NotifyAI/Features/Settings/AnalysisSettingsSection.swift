//
//  AnalysisSettingsSection.swift
//  NotifyAI
//

import NotifyAIServices
import SwiftUI

/// Summaries and speakers.
struct AnalysisSettingsSection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var analysis = settings.analysis

        Section {
            LanguageModelSettingsLink()
            Toggle(isOn: $analysis.summarizeWhileRecording) {
                SettingLabel(
                    "Schon während der Aufnahme zusammenfassen",
                    detail: "Ab 20 Minuten: fertige Kapitel werden laufend verdichtet, die Zusammenfassung steht Sekunden nach dem Stopp bereit. Benötigt das Live-Transkript."
                )
            }
            .disabled(!settings.transcription.liveTranscription)
            #if os(macOS)
            Toggle(isOn: $analysis.speakersFromAudioSource) {
                SettingLabel(
                    "Sprecher nach Audioquelle trennen",
                    detail: "Bei „Mikrofon + Systemton“ wird deine Stimme als „Ich“ und der Ton der App als „Andere“ beschriftet. Mit „Sprecher erkennen“ werden die anderen zusätzlich nach Stimme getrennt und benannt. Ist genau eine teilnehmende Person eingetragen, erscheint ihr Name."
                )
            }
            #endif
        } header: {
            Text("Auswertung")
        } footer: {
            Text("Pausiert, wenn das Gerät warm wird oder der Stromsparmodus aktiv ist.")
        }
    }
}

/// A setting's title with an explanation below it.
struct SettingLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
