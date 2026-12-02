//
//  StorageSettingsModelTests.swift
//  NotifyAITests
//
//  Deleting the downloaded models from the storage settings: order, failure, one at a time.
//

import Foundation
@testable import NotifyAI
import Testing

@Suite("Storage settings model", .timeLimit(.minutes(1)))
@MainActor
struct StorageSettingsModelTests {
    private struct Failure: LocalizedError {
        var errorDescription: String? { "In use." }
    }

    /// Records its position in the shared log, and fails or waits for a gate when asked to.
    private final class Store: ModelRemoving {
        let name: String
        let log: Log
        var failure: Failure?
        var gate: (@Sendable () async -> Void)?

        init(_ name: String, log: Log) {
            self.name = name
            self.log = log
        }

        func deleteAll() async throws {
            await gate?()
            log.entries.append(name)
            if let failure { throw failure }
        }
    }

    private final class Log {
        var entries: [String] = []
    }

    @Test("Every store is emptied in order, then the speech packs are released")
    func deletesInOrder() async {
        let log = Log()
        let model = StorageSettingsModel()
        let done = await model.deleteModels(in: [Store("whisper", log: log), Store("neural", log: log)]) {
            log.entries.append("packs")
        }
        #expect(done)
        #expect(log.entries == ["whisper", "neural", "packs"])
        #expect(model.modelMessage == nil)
        #expect(!model.isDeletingModels)
    }

    @Test("The first failure stops the run, is reported and keeps the speech packs")
    func stopsAtTheFirstFailure() async {
        let log = Log()
        let whisper = Store("whisper", log: log)
        whisper.failure = Failure()
        let model = StorageSettingsModel()
        let done = await model.deleteModels(in: [whisper, Store("neural", log: log)]) {
            log.entries.append("packs")
        }
        #expect(!done)
        #expect(log.entries == ["whisper"])
        #expect(model.modelMessage == "In use.")
        #expect(!model.isDeletingModels)
    }

    @Test("A second request while one runs is ignored")
    func ignoresConcurrentRequests() async {
        let log = Log()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let store = Store("whisper", log: log)
        store.gate = { for await _ in stream { return } }
        let model = StorageSettingsModel()
        let first = Task { await model.deleteModels(in: [store]) {} }
        while !model.isDeletingModels { await Task.yield() }
        let second = await model.deleteModels(in: [Store("neural", log: log)]) {}
        #expect(!second)
        continuation.yield()
        #expect(await first.value)
        #expect(log.entries == ["whisper"])
    }
}
