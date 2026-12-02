//
//  CollectionViews.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIPersistence
import NotifyAIServices
import SwiftData
import SwiftUI

/// The notes a summary across several notes was made from; tapping one opens it.
struct CollectionSourcesView: View {
    let note: Note
    @Query private var sources: [Note]
    @Environment(AppNavigation.self) private var navigation

    init(note: Note) {
        self.note = note
        let ids = note.sourceNoteIDs
        _sources = Query(filter: #Predicate<Note> { ids.contains($0.id) }, sort: \Note.createdAt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Text("Diese Zusammenfassung wurde aus den Zusammenfassungen dieser Notizen erstellt. „Neu zusammenfassen“ liest sie erneut, mit allen Änderungen seither.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let missing = note.sourceNoteIDs.count - sources.count
            if missing > 0 {
                Label(
                    missing == 1
                        ? String(localized: "Eine Notiz wurde inzwischen gelöscht.")
                        : String(localized: "\(missing) Notizen wurden inzwischen gelöscht."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
                .foregroundStyle(.orange)
            }
            ForEach(sources) { source in
                Button {
                    navigation.selectedNoteID = source.id
                } label: {
                    HStack(alignment: .top, spacing: Theme.Spacing.medium) {
                        NoteKindIcon(kind: source.kind)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.title)
                                .font(.body.weight(.semibold))
                                .multilineTextAlignment(.leading)
                            Text(source.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !source.summaryOverview.isEmpty {
                                Text(source.summaryOverview)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(Theme.Spacing.medium)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            }
        }
    }
}
