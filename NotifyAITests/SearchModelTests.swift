//
//  SearchModelTests.swift
//  NotifyAITests
//
//  The search's own embedding model in Core ML (ml/README.md): its tokenizer against Hugging
//  Face's, its vectors, and that the app ships it with weights learned for it.
//  NOTIFYAI_SEARCH_MODELS names folders to test other models (ml/install_model.sh).
//

import Foundation
@testable import NotifyAIKnowledge
@testable import NotifyAISupport
import Testing

enum SearchModelFixtures {
    /// Folders with a compiled model: the one the app ships unless others are named.
    static var directories: [URL] {
        if let paths = ProcessInfo.processInfo.environment["NOTIFYAI_SEARCH_MODELS"] {
            return paths.split(separator: ":").map { URL(filePath: String($0), directoryHint: .isDirectory) }
        }
        return CoreMLSentenceEmbedder.bundledDirectory.map { [$0] } ?? []
    }
}

private struct TokenizerParity: Decodable {
    struct Case: Decodable {
        let text: String
        let ids: [Int32]
    }

    let maximumLength: Int
    let cases: [Case]
}

private final class SearchModelBundleMarker {}

@Suite("Search model (Core ML)")
struct SearchModelTests {
    @Test("The app ships a model, installed for Latin script, with weights learned for it")
    func bundledModel() throws {
        let embedder = try #require(CoreMLSentenceEmbedder.bundled(fallback: NoEmbedding()))
        #expect(embedder.modelStatus(for: "de") == .installed)
        #expect(embedder.modelStatus(for: "ja") == .unsupported)
        #expect(embedder.vector(for: "Guten Morgen", languageCode: "de") != nil)
        #expect(embedder.vector(for: "おはようございます", languageCode: "ja") == nil)

        let space = try #require(embedder.space(for: "de"))
        #expect(RelevanceModels.shipped.searchDecision(for: space) != nil, "\(space)")
        #expect(RelevanceModels.shipped.relatedFamily(for: space) == space)
    }

    @Test("The tokenizer produces Hugging Face's ids")
    func tokenizerParity() throws {
        let url = try #require(Bundle(for: SearchModelBundleMarker.self).url(forResource: "TokenizerParity", withExtension: "json"))
        let fixture = try JSONDecoder().decode(TokenizerParity.self, from: Data(contentsOf: url))
        for directory in SearchModelFixtures.directories {
            let manifest = try JSONDecoder().decode(CoreMLSentenceEmbedder.Manifest.self, from: Data(contentsOf: directory.appending(path: "manifest.json")))
            let tokenizer = try SentencePieceTokenizer(
                vocabulary: Data(contentsOf: directory.appending(path: "vocabulary.bin")),
                special: .init(unknownID: manifest.unknownID, beginID: manifest.beginID, endID: manifest.endID, paddingID: manifest.paddingID)
            )
            let mismatches = fixture.cases.filter { tokenizer.encode($0.text, maximumLength: fixture.maximumLength) != $0.ids }
            #expect(mismatches.isEmpty, "\(mismatches.count) of \(fixture.cases.count) differ, e.g. \(mismatches.prefix(3).map(\.text))")
        }
    }

    @Test("Questions find the passage that answers them, across languages")
    func vectors() throws {
        for directory in SearchModelFixtures.directories {
            let embedder = try CoreMLSentenceEmbedder(directory: directory)
            let question = try #require(embedder.queryVector(for: "Wie hoch ist das Budget der Kampagne?", languageCode: "de"))
            let english = try #require(embedder.queryVector(for: "How much money does the campaign have?", languageCode: "en"))
            let answer = try #require(embedder.vector(for: "Das Budget liegt bei zwölftausend Euro, das ist schon freigegeben.", languageCode: "de"))
            let other = try #require(embedder.vector(for: "Der Hund vom Nachbarn heißt Bello und bellt nachts.", languageCode: "de"))
            #expect(question.values.count == 384)
            #expect(question.similarity(to: answer) > question.similarity(to: other) + 0.05)
            #expect(english.similarity(to: answer) > english.similarity(to: other) + 0.05)
            // German and English share one space; other scripts go to the fallback.
            #expect(embedder.space(for: "de") == embedder.space(for: "en"))
            #expect(embedder.space(for: "ja") != embedder.space(for: "de"))
        }
    }
}
