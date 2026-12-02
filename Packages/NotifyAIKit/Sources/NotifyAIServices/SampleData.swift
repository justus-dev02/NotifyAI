//
//  SampleData.swift
//  NotifyAIServices
//

#if DEBUG
import Foundation
import NotifyAICore
import NotifyAIPersistence
import NotifyAISupport

/// Notes with summaries for the UI tests. Only in debug builds; the released app
/// never contains them.
@MainActor
public enum SampleData {
    /// Inserts two finished notes into the services' store.
    public static func insertUITestNotes(into services: ServiceContainer, now: Date = .now) throws {
        let store = services.store
        let weekly = Note(title: "Weekly Marketing", isTitleUserDefined: true, createdAt: now, kind: .document, status: .ready,
                          participants: ["Anna", "Ben"], bodyText: "Anna erstellt die Präsentation bis Freitag. Ben prüft das Budget.")
        weekly.summary = NoteSummary(
            overview: "Planung der Herbstkampagne.",
            outline: [SummaryOutlineItem(title: "Start", text: "Die Kampagne startet im Oktober.")],
            source: .extractive
        )
        let review = Note(title: "Projekt-Review", isTitleUserDefined: true, createdAt: now.addingTimeInterval(-86_400), kind: .document,
                          status: .ready, bodyText: "Die Dokumentation muss aktualisiert werden.")
        review.summary = NoteSummary(
            overview: "Rückblick auf das Projekt.",
            source: .extractive
        )
        try store.insert(weekly)
        try store.insert(review)
    }
}
#endif
