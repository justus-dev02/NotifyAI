//
//  LanguageModelStore.swift
//  NotifyAILanguageModels
//

import Foundation
import NotifyAIPersistence

/// Where the downloaded language models live: one folder per model below
/// `Models/LanguageModels`, holding the Hugging Face cache of that model. A model counts as
/// installed only when its download finished completely for the catalog's revision: the
/// marker file holds the revision and the snapshot folder, so a catalog update that pins a
/// new commit asks for the new download instead of loading old files.
package struct LanguageModelStore: Sendable {
    package let directory: URL

    private static let readyMarkerName = ".notifyai-ready"

    package init(directory: URL) {
        self.directory = directory
    }

    /// "mlx-community/Qwen3-4B-4bit" becomes "mlx-community--Qwen3-4B-4bit", one level.
    package func folder(for model: LocalLanguageModel) -> URL {
        directory.appending(path: model.repository.replacingOccurrences(of: "/", with: "--"), directoryHint: .isDirectory)
    }

    package func isInstalled(_ model: LocalLanguageModel) -> Bool {
        modelDirectory(for: model) != nil
    }

    /// The folder with the model's files (`config.json`, weights, tokenizer), if installed.
    package func modelDirectory(for model: LocalLanguageModel) -> URL? {
        guard let data = FileManager.default.contents(atPath: readyMarker(for: model).path(percentEncoded: false)) else { return nil }
        guard let text = String(bytes: data, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n").map(String.init)
        guard lines.count == 2, lines[0] == model.revision else { return nil }
        let directory = folder(for: model).appending(path: lines[1], directoryHint: .isDirectory)
        let config = directory.appending(path: "config.json").path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: config) ? directory : nil
    }

    /// Records a finished download: the revision and the snapshot folder, relative to the
    /// model's folder so the record survives a moved container.
    func markReady(_ model: LocalLanguageModel, snapshot: URL) throws {
        let base = folder(for: model).standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let path = snapshot.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        guard path.hasPrefix(base) else { throw LocalModelError.notInstalled(model.name) }
        let relative = path.dropFirst(base.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        try Data("\(model.revision)\n\(relative)".utf8).write(to: readyMarker(for: model), options: .atomic)
    }

    /// Bytes on disk, including a partial download.
    package func sizeOnDisk(of model: LocalLanguageModel) -> Int64 {
        StorageLocations.allocatedSize(of: folder(for: model))
    }

    package func delete(_ model: LocalLanguageModel) throws {
        let folder = folder(for: model)
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// Removes every model, including folders of models no longer in the catalog.
    package func deleteAll() throws {
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for item in contents {
            try fileManager.removeItem(at: item)
        }
    }

    private func readyMarker(for model: LocalLanguageModel) -> URL {
        folder(for: model).appending(path: Self.readyMarkerName, directoryHint: .notDirectory)
    }
}
