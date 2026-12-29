//
//  LocalLanguageModel.swift
//  NotifyAILanguageModels
//

import Foundation
internal import MLXLMCommon
import NotifyAISupport

/// A language model the user can download from Hugging Face and run on this device with MLX.
///
/// The catalog is curated rather than open: every entry is an instruction-tuned model in MLX
/// format whose architecture `MLXLLM` supports, that writes German, and that follows the
/// summary's output schema under grammar-constrained decoding. Each is pinned to one commit,
/// so the download is exactly the files the size and the app's behaviour were checked with.
/// Models that always reason before answering are left out: a summary does not need the
/// reasoning, and it would multiply the time.
public struct LocalLanguageModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let vendor: String
    /// What the model is good for, one short sentence.
    public let summary: String
    /// Hugging Face repository ("mlx-community/Qwen3-4B-4bit").
    public let repository: String
    /// The commit the download is pinned to.
    public let revision: String
    /// Bytes of the files the download fetches.
    public let downloadSize: Int64
    /// Physical memory the device needs: the weights, the context and the rest of the app.
    public let requiredMemory: Int64
    public let license: String
    /// Recommended for most devices that can run it.
    public let isRecommended: Bool
    /// Stop tokens the chat template ends a turn with, where the tokenizer does not declare them.
    let extraEOSTokens: Set<String>

    /// The model's page on Hugging Face.
    public var sourceURL: URL? { URL(string: "https://huggingface.co/\(repository)") }

    /// The full terms of the license.
    public var licenseURL: URL? {
        switch vendor {
        case "Meta": URL(string: "https://www.llama.com/llama3_2/license/")
        case "Google": URL(string: "https://ai.google.dev/gemma/docs/gemma_4_license")
        default: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")
        }
    }

    /// Wording the license asks to be shown next to the model (Llama 3.2, section 1.b.i).
    public var attribution: String? { vendor == "Meta" ? "Built with Llama" : nil }

    /// What `MLXLLM` loads: the repository at its pinned commit, with the extra stop tokens.
    var configuration: ModelConfiguration {
        ModelConfiguration(id: repository, revision: revision, extraEOSTokens: extraEOSTokens)
    }

    /// The files a model needs: weights, configuration, tokenizer and chat template. The same
    /// patterns `MLXLLM` downloads with.
    static let downloadPatterns = ["*.safetensors", "*.json", "*.jinja"]

    /// Tokens of text one request may carry. Larger than the 1800 of Apple's 4096-token
    /// context, so long recordings need fewer condensing rounds; smaller on iOS, where the context's memory
    /// (about 150 KB per token for a 4B model) competes with the weights.
    public var inputTokenBudget: Int {
        #if os(iOS)
        3_000
        #else
        6_000
        #endif
    }

    /// Whether this device has enough memory. `physicalMemory` reports a little less than
    /// the nominal size ("8 GB" devices report about 7.5 GiB), hence the margin.
    public var fitsThisDevice: Bool {
        ProcessInfo.processInfo.physicalMemory + Self.memoryMargin >= UInt64(requiredMemory)
    }

    private static let memoryMargin: UInt64 = 768 * 1024 * 1024
    private static let gigabyte: Int64 = 1_000_000_000

    public static func model(id: String) -> Self? {
        catalog.first { $0.id == id }
    }

    /// Smallest first. Sizes and revisions as of the Hugging Face repositories' pinned commits.
    public static let catalog: [Self] = [
        Self(
            id: "qwen3-1.7b",
            name: "Qwen3 1.7B",
            vendor: "Alibaba Qwen",
            summary: String(localized: "Klein und schnell, auch für iPhones mit 8 GB.", bundle: .module),
            repository: "mlx-community/Qwen3-1.7B-4bit",
            revision: "3b1b1768f8f8cf8351c712464f906e86c2b8269e",
            downloadSize: 984_013_244,
            requiredMemory: 6 * gigabyte,
            license: "Apache 2.0",
            isRecommended: false,
            extraEOSTokens: ["<|im_end|>"]
        ),
        Self(
            id: "llama3.2-3b",
            name: "Llama 3.2 3B",
            vendor: "Meta",
            summary: String(localized: "Ausgewogen, offiziell auch für Deutsch trainiert.", bundle: .module),
            repository: "mlx-community/Llama-3.2-3B-Instruct-4bit",
            revision: "7f0dc925e0d0afb0322d96f9255cfddf2ba5636e",
            downloadSize: 1_824_807_894,
            requiredMemory: 8 * gigabyte,
            license: "Llama 3.2 Community License",
            isRecommended: false,
            extraEOSTokens: ["<|eot_id|>"]
        ),
        Self(
            id: "bonsai2-4b",
            name: "Ternary Bonsai 2 4B",
            vendor: "PrismML",
            summary: String(localized: "Ternäre Gewichte (−1, 0, +1): vier Milliarden Parameter in 2 GB.", bundle: .module),
            repository: "prism-ml/Ternary-Bonsai-2-4B-mlx-2bit",
            revision: "dff2caaa23fa8706164c44c10f1b58feb405f76a",
            downloadSize: 1_952_258_440,
            requiredMemory: 8 * gigabyte,
            license: "Apache 2.0",
            isRecommended: false,
            extraEOSTokens: ["<|im_end|>"]
        ),
        Self(
            id: "qwen3-4b",
            name: "Qwen3 4B",
            vendor: "Alibaba Qwen",
            summary: String(localized: "Gute Qualität bei mittlerer Größe, stark in Deutsch.", bundle: .module),
            repository: "mlx-community/Qwen3-4B-4bit",
            revision: "4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25",
            downloadSize: 2_278_969_756,
            requiredMemory: 8 * gigabyte,
            license: "Apache 2.0",
            isRecommended: true,
            extraEOSTokens: ["<|im_end|>"]
        ),
        Self(
            id: "gemma4-e2b",
            name: "Gemma 4 E2B",
            vendor: "Google",
            summary: String(localized: "Mehrsprachig, mit effizienter Architektur für Geräte.", bundle: .module),
            repository: "mlx-community/gemma-4-e2b-it-4bit",
            revision: "238767527555cb75a05732a84dff5d6ba0dd6809",
            downloadSize: 3_583_086_498,
            requiredMemory: 12 * gigabyte,
            license: "Apache 2.0",
            isRecommended: false,
            extraEOSTokens: ["<turn|>"]
        ),
        Self(
            id: "bonsai2-9b",
            name: "Ternary Bonsai 2 9B",
            vendor: "PrismML",
            summary: String(localized: "Ternäre Gewichte: neun Milliarden Parameter in 3,6 GB.", bundle: .module),
            repository: "prism-ml/Ternary-Bonsai-2-9B-mlx-2bit",
            revision: "f4e28a59531731c41b6dfac88cf271bd58f0a287",
            downloadSize: 3_612_071_522,
            requiredMemory: 12 * gigabyte,
            license: "Apache 2.0",
            isRecommended: false,
            extraEOSTokens: ["<|im_end|>"]
        ),
        Self(
            id: "qwen3-8b",
            name: "Qwen3 8B",
            vendor: "Alibaba Qwen",
            summary: String(localized: "Die beste Qualität im Katalog, für Macs mit 16 GB.", bundle: .module),
            repository: "mlx-community/Qwen3-8B-4bit",
            revision: "545dc4251c05440727734bcd94334791f6ab0192",
            downloadSize: 4_623_782_544,
            requiredMemory: 16 * gigabyte,
            license: "Apache 2.0",
            isRecommended: false,
            extraEOSTokens: ["<|im_end|>"]
        ),
        Self(
            id: "gemma4-e4b",
            name: "Gemma 4 E4B",
            vendor: "Google",
            summary: String(localized: "Die größere Gemma-Variante, für Macs mit 16 GB.", bundle: .module),
            repository: "mlx-community/gemma-4-e4b-it-4bit",
            revision: "475b9088d29754a3379866cf5aeb6b41acd313c2",
            downloadSize: 5_179_239_349,
            requiredMemory: 16 * gigabyte,
            license: "Apache 2.0",
            isRecommended: false,
            extraEOSTokens: ["<turn|>"]
        ),
    ]
}

extension LocalLanguageModel {
    /// Downloaded models run through Foundation Models' `LanguageModel` protocol, which
    /// exists from iOS / macOS 27, and through MLX on the GPU, which the simulator lacks.
    public static var isSupportedOnThisSystem: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        if #available(iOS 27.0, macOS 27.0, *) { true } else { false }
        #endif
    }

    /// Why downloaded models cannot run here, for the settings.
    public static var unsupportedSystemReason: String {
        #if targetEnvironment(simulator)
        String(localized: "Geladene Sprachmodelle laufen nur auf einem echten Gerät, nicht im Simulator.", bundle: .module)
        #elseif os(macOS)
        String(localized: "Geladene Sprachmodelle brauchen macOS 27 oder neuer.", bundle: .module)
        #else
        String(localized: "Geladene Sprachmodelle brauchen iOS 27 oder neuer.", bundle: .module)
        #endif
    }

    /// The catalog for this device: on the iPhone only models that leave room for the rest
    /// of the app, on the Mac and iPad everything. Models that need more memory than this
    /// device has stay listed but cannot be downloaded, so the choice is visible.
    @MainActor
    public static var catalogForThisDevice: [Self] {
        guard DeviceProfile.current == .phone else { return catalog }
        return catalog.filter { $0.requiredMemory <= 12 * gigabyte }
    }
}
