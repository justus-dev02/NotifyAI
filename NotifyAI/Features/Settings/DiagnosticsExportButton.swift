//
//  DiagnosticsExportButton.swift
//  NotifyAI
//

import NotifyAIServices
import SwiftUI
import UniformTypeIdentifiers

/// Creates a diagnosis report and lets the user save or share it. Nothing is sent
/// anywhere automatically.
struct DiagnosticsExportButton: View {
    @Environment(StorageMaintenance.self) private var storage
    @State private var model = DiagnosticsExportModel()

    var body: some View {
        Button {
            Task { await model.createReport(appVersion: Bundle.main.versionDescription, using: storage) }
        } label: {
            if model.isCreating {
                ProgressView().controlSize(.small)
            } else {
                Text("Diagnosebericht exportieren …")
            }
        }
        .disabled(model.isCreating)
        .fileExporter(
            isPresented: Binding(get: { model.document != nil }, set: { if !$0 { model.document = nil } }),
            document: model.document,
            contentType: .plainText,
            defaultFilename: "NotifyAI-Diagnose"
        ) { _ in
            model.document = nil
        }
    }
}

struct DiagnosticsDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]

    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

extension Bundle {
    /// "1.0 (1)".
    var versionDescription: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return "\(version) (\(build))"
    }
}
