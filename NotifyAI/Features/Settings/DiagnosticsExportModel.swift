//
//  DiagnosticsExportModel.swift
//  NotifyAI
//

import NotifyAIServices
import Observation

/// What the diagnosis export needs: the report text. `StorageMaintenance` is the implementation.
@MainActor
protocol DiagnosticsReporting {
    func makeDiagnosticsReport(appVersion: String) async -> String
}

extension StorageMaintenance: DiagnosticsReporting {}

/// View state of the diagnosis export: whether the report is being created and the document
/// to save once it exists.
@MainActor
@Observable
final class DiagnosticsExportModel {
    private(set) var isCreating = false
    /// Set when the report is ready; cleared when the user saved or dismissed it.
    var document: DiagnosticsDocument?

    func createReport(appVersion: String, using reporter: some DiagnosticsReporting) async {
        guard !isCreating else { return }
        isCreating = true
        defer { isCreating = false }
        document = DiagnosticsDocument(text: await reporter.makeDiagnosticsReport(appVersion: appVersion))
    }
}
