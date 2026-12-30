//
//  LegalView.swift
//  NotifyAI
//

import SwiftUI

/// A paragraph of a legal page.
struct LegalBlock: Identifiable {
    enum Kind {
        case heading
        case paragraph
        case bullet
    }

    let id: Int
    let kind: Kind
    let text: AttributedString
}

/// The legal pages, bundled so that they can be read offline.
///
/// `scripts/legal-texts.py` writes `NotifyAI/Legal/Legal-<name>-<language>.md` from `website/`,
/// and the CI checks that both say the same. The German texts are the binding version.
enum LegalDocument: String, CaseIterable, Identifiable {
    case privacyPolicy
    case terms
    case imprint

    var id: String { rawValue }

    var title: String {
        switch self {
        case .privacyPolicy: String(localized: "Datenschutzerklärung")
        case .terms: String(localized: "Nutzungsbedingungen")
        case .imprint: String(localized: "Impressum")
        }
    }

    /// German if the app runs in German, English otherwise.
    static var language: String {
        Bundle.main.preferredLocalizations.first?.hasPrefix("de") == true ? "de" : "en"
    }

    /// The document's paragraphs, empty if its file is missing from the bundle.
    func blocks(language: String = Self.language) -> [LegalBlock] {
        guard let url = Bundle.main.url(forResource: "Legal-\(rawValue)-\(language)", withExtension: "md"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let prefixes: [(String, LegalBlock.Kind)] = [("## ", .heading), ("- ", .bullet)]
        return source.split(separator: "\n\n").flatMap { group -> [(LegalBlock.Kind, String)] in
            // Lines of a paragraph, such as those of an address, stay together.
            var parts: [(LegalBlock.Kind, String)] = []
            for line in group.split(separator: "\n") {
                if let (prefix, kind) = prefixes.first(where: { line.hasPrefix($0.0) }) {
                    parts.append((kind, String(line.dropFirst(prefix.count))))
                } else if let last = parts.last, last.0 == .paragraph {
                    parts[parts.count - 1].1 += "\n" + line
                } else {
                    parts.append((.paragraph, String(line)))
                }
            }
            return parts
        }
        .enumerated()
        .map { index, part in
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            let text = (try? AttributedString(markdown: part.1, options: options)) ?? AttributedString(part.1)
            return LegalBlock(id: index, kind: part.0, text: text)
        }
    }
}

/// Settings → General: the privacy policy, the terms of use or the imprint.
struct LegalView: View {
    let document: LegalDocument
    @State private var blocks: [LegalBlock] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(blocks) { block in
                    switch block.kind {
                    case .heading:
                        Text(block.text)
                            .font(.headline)
                            .padding(.top, 12)
                            .accessibilityAddTraits(.isHeader)
                    case .paragraph:
                        Text(block.text)
                    case .bullet:
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: "•")
                                .accessibilityHidden(true)
                            Text(block.text)
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .settingsPage(verbatim: document.title)
        .task { blocks = document.blocks() }
    }
}
