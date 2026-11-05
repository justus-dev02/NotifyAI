//
//  NotifyAIMigrationPlan.swift
//  NotifyAIPersistence
//

import Foundation
import NotifyAICore
import SwiftData

enum NotifyAIMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            NotifyAISchemaV1.self, NotifyAISchemaV2.self, NotifyAISchemaV3.self,
            NotifyAISchemaV4.self, NotifyAISchemaV5.self, NotifyAISchemaV6.self, NotifyAISchemaV7.self, NotifyAISchemaV8.self,
        ]
    }
    static var stages: [MigrationStage] { [v1ToV2, v2ToV3, v3ToV4, v4ToV5, v5ToV6, v6ToV7, v7ToV8] }

    /// V2 only adds optional attributes, which SwiftData migrates without custom code.
    static var v1ToV2: MigrationStage {
        .lightweight(fromVersion: NotifyAISchemaV1.self, toVersion: NotifyAISchemaV2.self)
    }

    /// The schema change (new entity, renamed and new attributes) is inferred; afterwards
    /// every note's text moves from its row into its own `NoteContent`.
    static var v2ToV3: MigrationStage {
        .custom(fromVersion: NotifyAISchemaV2.self, toVersion: NotifyAISchemaV3.self, willMigrate: nil) { context in
            try moveTextIntoContent(in: context)
        }
    }

    /// Moves `legacyBodyText` into `content`, in batches so a large library never has all
    /// texts in memory at once.
    static func moveTextIntoContent(in context: ModelContext, batchSize: Int = 50) throws {
        var descriptor = FetchDescriptor<NotifyAISchemaV3.Note>(
            predicate: #Predicate { !$0.legacyBodyText.isEmpty },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        descriptor.fetchLimit = batchSize
        while true {
            let batch = try context.fetch(descriptor)
            guard !batch.isEmpty else { break }
            for note in batch {
                let text = note.legacyBodyText
                let content = NotifyAISchemaV3.NoteContent(text: text)
                context.insert(content)
                note.content = content
                note.textLength = text.count
                note.contentRevision = 1
                note.legacyBodyText = ""
            }
            try context.save()
        }
    }

    /// V5 only adds optional attributes and new entities.
    static var v4ToV5: MigrationStage {
        .lightweight(fromVersion: NotifyAISchemaV4.self, toVersion: NotifyAISchemaV5.self)
    }

    /// V6 only adds an optional attribute and one with a default value.
    static var v5ToV6: MigrationStage {
        .lightweight(fromVersion: NotifyAISchemaV5.self, toVersion: NotifyAISchemaV6.self)
    }

    /// V7 only adds attributes with default values.
    static var v6ToV7: MigrationStage {
        .lightweight(fromVersion: NotifyAISchemaV6.self, toVersion: NotifyAISchemaV7.self)
    }

    /// V8 only adds an attribute with a default value.
    static var v7ToV8: MigrationStage {
        .lightweight(fromVersion: NotifyAISchemaV7.self, toVersion: NotifyAISchemaV8.self)
    }

    /// The new entity and relationship are inferred; afterwards the tasks move out of every
    /// summary's JSON into `NoteTask` rows.
    static var v3ToV4: MigrationStage {
        .custom(fromVersion: NotifyAISchemaV3.self, toVersion: NotifyAISchemaV4.self, willMigrate: nil) { context in
            try moveTasksIntoRows(in: context)
        }
    }

    /// Turns the tasks of each summary into `NoteTask` rows and removes them from the JSON,
    /// in batches so a large library is never in memory at once. Notes whose summary cannot
    /// be decoded keep it unchanged.
    static func moveTasksIntoRows(in context: ModelContext, batchSize: Int = 50) throws {
        var descriptor = FetchDescriptor<NotifyAISchemaV4.Note>(
            predicate: #Predicate { $0.summaryData != nil },
            sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)]
        )
        descriptor.fetchLimit = batchSize
        var offset = 0
        while true {
            descriptor.fetchOffset = offset
            let batch = try context.fetch(descriptor)
            guard !batch.isEmpty else { break }
            for note in batch {
                guard let data = note.summaryData,
                      let summary = try? JSONDecoder().decode(NoteSummary.self, from: data),
                      !summary.actionItems.isEmpty
                else { continue }
                // The content itself does not change, so the search index keeps the note.
                moveTasks(of: summary, into: note, in: context)
            }
            try context.save()
            offset += batch.count
        }
    }

    /// Stores the summary of a V4 note as V4 did: the tasks as `NoteTask` rows with their
    /// resolved due dates, everything else as JSON.
    private static func moveTasks(of summary: NoteSummary, into note: NotifyAISchemaV4.Note, in context: ModelContext) {
        let resolver = DueDateResolver()
        note.tasks = summary.actionItems.enumerated().map { position, item in
            let task = NotifyAISchemaV4.NoteTask(
                id: item.id,
                task: item.task,
                owner: item.owner,
                due: item.due,
                dueDate: item.due.flatMap { resolver.resolve($0, relativeTo: note.createdAt) },
                isDone: item.isDone,
                position: position,
                sourceTime: summary.sourceTimes[item.task]
            )
            context.insert(task)
            return task
        }
        var stored = summary
        stored.actionItems = []
        note.summaryData = try? JSONEncoder().encode(stored)
    }
}
