//
//  NoteLabelsRow.swift
//  NotifyAI
//

import DesignSystem
import NotifyAICore
import NotifyAIPersistence
import NotifyAIServices
import SwiftUI

/// The labels of a note, with adding and removing.
///
/// A label names the context the text often does not say ("Samsung", "Projekt Atlas"). The
/// search uses it right away ("Samsung: Was wurde zum Budget entschieden?"); the summary the
/// next time the note is summarized.
struct NoteLabelsRow: View {
    let note: Note
    @State private var isAdding = false

    var body: some View {
        FlowLayout(spacing: Theme.Spacing.small) {
            ForEach(note.labels, id: \.self) { label in
                LabelChip(name: label, note: note)
            }
            Button {
                isAdding = true
            } label: {
                AddLabelChip()
            }
            .buttonStyle(.plain)
            .help("Label hinzufügen, z. B. deine Firma oder ein Projekt")
            .accessibilityLabel("Label hinzufügen")
            .popover(isPresented: $isAdding, arrowEdge: .bottom) {
                LabelPicker(note: note)
                    // A small bubble on iPhone too, instead of a sheet over the whole screen.
                    .presentationCompactAdaptation(.popover)
            }
        }
    }
}

/// "+ Label": shaped like a label, with a dashed outline, so it reads as the empty place for one.
private struct AddLabelChip: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "plus")
                .font(.caption.weight(.bold))
            Text("Label")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.accentColor.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])))
        .contentShape(Capsule())
    }
}

/// A label of the note; the menu removes it.
private struct LabelChip: View {
    let name: String
    let note: Note
    @Environment(NoteLabels.self) private var labels

    var body: some View {
        Menu {
            Button("Label entfernen", systemImage: "tag.slash", role: .destructive) {
                labels.remove(name, from: note)
            }
        } label: {
            Tag(text: name, systemImage: "tag.fill", tint: .accentColor)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Label \(name)")
    }
}

/// Adds a new label or one that other notes already have.
private struct LabelPicker: View {
    let note: Note
    @Environment(NoteLabels.self) private var labels
    @Environment(\.dismiss) private var dismiss
    @State private var newLabel = ""
    @State private var known: [LabelUsage] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Text("Label hinzufügen")
                .font(.headline)
            HStack(spacing: Theme.Spacing.small) {
                TextField("Firma, Projekt, Kurs …", text: $newLabel)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { add(newLabel) }
                Button("Hinzufügen", systemImage: "plus.circle.fill") { add(newLabel) }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .buttonStyle(.borderless)
                    .disabled(NoteLabel.normalized(newLabel) == nil)
            }
            let suggestions = suggestions
            if !suggestions.isEmpty {
                FlowLayout(spacing: Theme.Spacing.small) {
                    ForEach(suggestions) { usage in
                        Button { add(usage.name) } label: {
                            Tag(text: usage.name, systemImage: "tag", tint: .accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text("Labels ordnen Notizen und helfen „Notizen fragen“ und der Zusammenfassung.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.large)
        .frame(width: 300)
        .onAppear { known = labels.all() }
    }

    /// Labels of other notes this note does not have yet, matching what is typed.
    private var suggestions: [LabelUsage] {
        let own = Set(note.labels.map(NoteLabel.key))
        let typed = NoteLabel.key(newLabel)
        return known.filter { !own.contains($0.id) && (typed.isEmpty || $0.id.contains(typed)) }.prefix(8).map { $0 }
    }

    private func add(_ label: String) {
        guard labels.add(label, to: note) else { return }
        dismiss()
    }
}
