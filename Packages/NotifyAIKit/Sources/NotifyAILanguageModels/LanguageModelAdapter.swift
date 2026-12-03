//
//  LanguageModelAdapter.swift
//  NotifyAILanguageModels
//

import Foundation

/// A LoRA adapter that ships with the app and specializes one downloaded model for one task.
///
/// Trained on this Mac with ml/train_title_adapter.py (ml/README.md). It holds only the
/// low-rank weights (a few MB); the model it belongs to keeps its own weights, and the
/// adapted model shares them (`AdaptedModelLoader`), so an adapter costs no second copy.
///
/// Apple's on-device model cannot take one: Apple's adapters (`.fmadapter`) were deprecated
/// in iOS / macOS 26.4 and removed in 27.0.
package struct LanguageModelAdapter: Hashable, Sendable {
    /// Folder below `Adapters/` in the module's resources.
    package let name: String
    /// The catalog id of the model the adapter was trained on; it fits no other.
    package let baseModelID: LocalLanguageModel.ID

    /// Names the parts of the summary's outline ("Verlauf"): `OutlineTitlePrompt`.
    package static let outlineTitles = Self(name: "outline-titles-qwen3-4b", baseModelID: "qwen3-4b")

    /// The adapter's folder (`adapter_config.json`, `adapters.safetensors`), or `nil` if this
    /// build does not contain it.
    package var directory: URL? {
        guard let directory = Bundle.module.resourceURL?
            .appending(components: "Adapters", name, directoryHint: .isDirectory)
        else { return nil }
        let weights = directory.appending(component: "adapters.safetensors")
        return FileManager.default.fileExists(atPath: weights.path(percentEncoded: false)) ? directory : nil
    }

    /// Whether the adapter can be used with `engine`.
    package func fits(_ engine: LanguageModelEngine) -> Bool {
        guard case .local(let model) = engine else { return false }
        return model.id == baseModelID
    }
}
