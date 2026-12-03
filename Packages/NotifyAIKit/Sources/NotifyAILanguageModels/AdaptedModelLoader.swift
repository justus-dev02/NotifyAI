//
//  AdaptedModelLoader.swift
//  NotifyAILanguageModels
//

import Foundation
internal import MLX
internal import MLXLLM
internal import MLXLMCommon
internal import MLXNN

/// Builds a model with a LoRA adapter that shares the weights of the loaded base model.
///
/// An adapter changes the model's layers, so it cannot be put into the base model itself:
/// a summary running at the same time would suddenly generate with it. Loading the model a
/// second time would double the memory (2–5 GB). Instead a new model of the same
/// architecture gets the base model's weight arrays (references, not copies) and the
/// adapter's layers on top: the adapter's few MB are all the memory it adds.
@available(iOS 27.0, macOS 27.0, *)
enum AdaptedModelLoader {
    static func container(sharing base: ModelContainer, folder: URL, adapter: URL) async throws -> ModelContainer {
        let configuration = try Data(contentsOf: folder.appending(component: "config.json"))
        let baseConfiguration = try JSONDecoder().decode(BaseConfiguration.self, from: configuration)
        let lora = try LoRAContainer.from(directory: adapter)

        // The architecture, without weights.
        let model = try await LLMTypeRegistry.shared.createModel(
            configuration: configuration,
            modelType: baseConfiguration.modelType
        )
        let context = try await base.perform(nonSendable: model) { context, model in
            let weights = context.model.parameters()
            let flattened = Dictionary(weights.flattened(), uniquingKeysWith: { first, _ in first })
            // The same layers as the base model are quantized, with its settings, so its
            // quantized weights fit.
            if let quantization = baseConfiguration.perLayerQuantization {
                quantize(model: model) { path, _ in
                    guard flattened["\(path).scales"] != nil else { return nil }
                    return quantization.quantization(layer: path)?.asTuple
                }
            }
            try model.update(parameters: weights, verify: [.all])
            try model.load(adapter: lora)
            model.train(false)
            return Transfer(ModelContext(
                configuration: context.configuration,
                model: model,
                processor: context.processor,
                tokenizer: context.tokenizer
            ))
        }
        return ModelContainer(context: context.value)
    }

    /// Hands the new context out of the base container's lock. Its model is new; processor
    /// and tokenizer are shared and read-only during generation.
    private struct Transfer: @unchecked Sendable {
        let value: ModelContext
        init(_ value: ModelContext) { self.value = value }
    }
}
