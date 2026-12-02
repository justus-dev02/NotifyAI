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

    /// The task entity and relationship are inferred. V4 moved each summary's tasks into
    /// rows of their own; the app has no tasks anymore, so they stay where they were, and the
    /// summary's decoder ignores them.
    static var v3ToV4: MigrationStage {
        .lightweight(fromVersion: NotifyAISchemaV3.self, toVersion: NotifyAISchemaV4.self)
    }
}
