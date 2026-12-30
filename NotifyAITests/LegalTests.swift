//
//  LegalTests.swift
//  NotifyAITests
//
//  The legal pages in the settings: bundled, complete and without leftover markup.
//

import Foundation
@testable import NotifyAI
import Testing

@Suite("Legal pages")
@MainActor
struct LegalTests {
    @Test("Every page is bundled in both languages and names the provider", arguments: LegalDocument.allCases, ["de", "en"])
    func pages(document: LegalDocument, language: String) {
        let blocks = document.blocks(language: language)
        #expect(blocks.contains { $0.kind == .heading })
        let text = blocks.map { String($0.text.characters) }.joined(separator: "\n")
        #expect(text.contains("Justus Schmiernow"))
        #expect(text.contains("support@electricitybird.eu"))
        #expect(!text.contains("]("))
        #expect(!text.contains("**"))
        #expect(!text.contains("## "))
    }

    @Test("The translation has the sections of the German page", arguments: LegalDocument.allCases)
    func sections(document: LegalDocument) {
        #expect(document.blocks(language: "de").map(\.kind) == document.blocks(language: "en").map(\.kind))
    }

    @Test("The lines of the address stay one paragraph")
    func address() {
        let texts = LegalDocument.imprint.blocks(language: "de").map { String($0.text.characters) }
        #expect(texts.contains { $0.hasPrefix("Justus Schmiernow\nc/o") && $0.hasSuffix("Deutschland") })
    }
}
