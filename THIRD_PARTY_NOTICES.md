# Hinweise zu Drittanbieter-Software

NotifyAI selbst steht unter der [MIT-Lizenz](LICENSE). Die App enthält die folgenden Bibliotheken und das Modell der
Suche und lädt auf Wunsch weitere Modelle. Dieselben Angaben stehen in der App unter **Einstellungen → Allgemein → Lizenzen**,
mit den vollständigen Lizenztexten aus `NotifyAI/Licenses/` (aus den Paketen kopiert).

Stand: Versionen aus `Package.resolved` (EventSource 1.6.1, FluidAudio 0.17.7, mlx-swift 0.33.0,
mlx-swift-lm 3.33.0, swift-collections 1.3.0, swift-crypto 4.5.2, swift-huggingface 1.0.1, swift-jinja 3.2.1,
swift-numerics 1.1.1, swift-transformers 1.4.0, WhisperKit 1.1.1, yyjson 0.13.0). Bei einem Update der Pakete diese Liste und die
Lizenztexte prüfen.

## In der App enthaltene Bibliotheken

| Bibliothek | Lizenz | Copyright | Hinweis |
|---|---|---|---|
| [WhisperKit](https://github.com/argmaxinc/WhisperKit) | MIT | © 2024 argmax, inc. | |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Apache-2.0 | Fluid Inference | Ohne die optionalen Teile für Sprachsynthese (Trait `NemoTextProcessing` abgewählt) |
| [VBx](https://github.com/BUTSpeechFIT/VBx) | Apache-2.0 | © 2021–2024 BUT Speech@FIT | Teil von FluidAudio |
| [fastcluster](https://danifold.net/fastcluster.html) | BSD-2-Clause | © 2011 Daniel Müllner, © Google Inc. | Teil von FluidAudio |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | Apache-2.0 | © 2022 Hugging Face SAS | auch in Teilen von WhisperKit enthalten |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | Apache-2.0 | © 2025 Hugging Face SAS | Download der Sprachmodelle |
| [swift-jinja](https://github.com/huggingface/swift-jinja) | Apache-2.0 | © 2022 Hugging Face SAS | über swift-transformers |
| [MLX Swift](https://github.com/ml-explore/mlx-swift) | MIT | © 2023 ml-explore, Apple Inc. | enthält MLX, MLX C, PocketFFT (BSD-3-Clause), {fmt} (MIT), JSON for Modern C++ (MIT) und metal-cpp (Apache-2.0) |
| [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) | MIT | © 2024 ml-explore | |
| [XGrammar](https://github.com/mlc-ai/xgrammar) | Apache-2.0 | © 2024 XGrammar Contributors | Teil von MLX Swift LM; enthält picojson (BSD-2-Clause) und DLPack (Apache-2.0) |
| [EventSource](https://github.com/mattt/EventSource) | MIT | © 2025 Mattt | über swift-huggingface |
| [yyjson](https://github.com/ibireme/yyjson) | MIT | © 2020 YaoYuan | über swift-transformers |
| [Swift Crypto](https://github.com/apple/swift-crypto) | Apache-2.0 | © 2019 The SwiftCrypto Project | über swift-transformers; nutzt auf Apple-Geräten CryptoKit |
| [Swift Collections](https://github.com/apple/swift-collections) | Apache-2.0 mit Runtime Library Exception | Apple Inc. und die Swift-Autoren | über WhisperKit |
| [Swift Numerics](https://github.com/apple/swift-numerics) | Apache-2.0 mit Runtime Library Exception | Apple Inc. und die Swift-Autoren | über MLX Swift |

`swift-argument-parser` (Kommandozeilenwerkzeuge), `swift-syntax` (Makros beim Übersetzen) und `swift-asn1` stehen in
`Package.resolved`, sind aber nicht in der App enthalten.

## In der App enthaltenes Modell

| Modell | Lizenz | Copyright | Änderungen |
|---|---|---|---|
| [Multilingual-E5-small](https://huggingface.co/intfloat/multilingual-e5-small) | MIT | © Microsoft Corporation | Vokabular auf lateinische Schrift verkleinert, mit synthetischen Fragen nachtrainiert, in Core ML umgewandelt, 8 Bit ([ml/README.md](ml/README.md)) |

Lizenztext aus [microsoft/unilm](https://github.com/microsoft/unilm/blob/master/LICENSE), dem Repository des Modells.

## Weitere Modelle (nicht in der App, Download auf Wunsch von Hugging Face)

| Modell | Lizenz | Namensnennung | Änderungen |
|---|---|---|---|
| [Whisper](https://huggingface.co/argmaxinc/whisperkit-coreml) | MIT | © 2022 OpenAI; Core-ML-Fassung argmax, inc. | in Core ML umgewandelt (argmax) |
| [Parakeet Ultra](https://huggingface.co/FluidInference/parakeet-ultra-coreml) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | NVIDIA ([parakeet-tdt-0.6b-v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)), Moondream ([parakeet-ultra](https://huggingface.co/moondream/parakeet-ultra)), Fluid Inference | nachtrainiert (Moondream), in Core ML umgewandelt, Encoder 8 Bit (Fluid Inference) |
| [Speaker Diarization Community-1](https://huggingface.co/FluidInference/speaker-diarization-coreml) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | pyannote ([speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1)), WeSpeaker, BUT Speech@FIT (PLDA), Fluid Inference | in Core ML umgewandelt (Fluid Inference) |
| [Qwen3](https://huggingface.co/Qwen) 1.7B, 4B, 8B | Apache-2.0 | Alibaba Cloud | MLX-Format, 4 Bit (mlx-community) |
| [Llama 3.2 3B](https://huggingface.co/meta-llama/Llama-3.2-3B-Instruct) | [Llama 3.2 Community License](https://www.llama.com/llama3_2/license/) | **Built with Llama.** © Meta Platforms, Inc. | MLX-Format, 4 Bit (mlx-community) |
| [Gemma 4](https://huggingface.co/google/gemma-4-E2B-it) E2B, E4B | [Apache-2.0](https://ai.google.dev/gemma/docs/gemma_4_license) | Google DeepMind | MLX-Format, 4 Bit (mlx-community) |
| [Ternary Bonsai 2](https://huggingface.co/prism-ml) 4B, 9B | Apache-2.0 | PrismML | MLX-Format, 2 Bit |

Die Sprechererkennung nutzt die Community-1-Dateien des Repos (`Segmentation`, `FBank`, `Embedding`, `PldaRho`,
`plda-parameters.json`); deren Lizenzumfang beschreibt die
[NOTICE.md](https://huggingface.co/FluidInference/speaker-diarization-coreml/blob/main/NOTICE.md) des Repos.

Apples Systemmodelle (Apple Intelligence, `NLContextualEmbedding`, Apple Speech) gehören zum Betriebssystem und sind
hier nicht aufgeführt.
