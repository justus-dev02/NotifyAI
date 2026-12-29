//
//  LicensesView.swift
//  NotifyAI
//

import SwiftUI

/// Software and models NotifyAI contains or downloads, with the notices their licenses ask for.
///
/// The license texts are bundled from `NotifyAI/Licenses` (`License-<name>.txt`), copied
/// verbatim from the packages' checkouts; `THIRD_PARTY_NOTICES.md` lists the same entries.
/// Only the search's model is part of the app. The others are downloaded from Hugging Face when
/// asked to in the settings and named with their attribution (CC BY 4.0 requires it).
struct Acknowledgement: Identifiable {
    enum Kind {
        case library
        case model
    }

    let name: String
    let kind: Kind
    /// SPDX-like name of the license, e.g. "MIT" or "CC BY 4.0".
    let license: String
    let copyright: String
    let source: String
    /// Bundled license text (`License-<file>.txt`), for licenses that ask for their text to be shipped.
    var licenseFile: String?
    /// Where the license is published, for licenses that ask for a link (Creative Commons).
    var licenseLink: String?
    /// What the entry is, where it is used and what was changed.
    var note: String?

    var id: String { name }

    /// The text of `licenseFile`, or `nil` if the entry has none.
    var licenseText: String? {
        guard let licenseFile, let url = Bundle.main.url(forResource: "License-\(licenseFile)", withExtension: "txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// NotifyAI itself.
    static let app = Self(
        name: "NotifyAI",
        kind: .library,
        license: "MIT",
        copyright: "Copyright (c) 2026 Justus Schmiernow",
        source: "https://github.com/justus-dev02/NotifyAI",
        licenseFile: "NotifyAI"
    )

    static var all: [Self] {
        [
            Self(
                name: "WhisperKit",
                kind: .library,
                license: "MIT",
                copyright: "Copyright (c) 2024 argmax, inc.",
                source: "https://github.com/argmaxinc/WhisperKit",
                licenseFile: "WhisperKit"
            ),
            Self(
                name: "FluidAudio",
                kind: .library,
                license: "Apache-2.0",
                copyright: "Copyright Fluid Inference",
                source: "https://github.com/FluidInference/FluidAudio",
                licenseFile: "Apache-2.0"
            ),
            Self(
                name: "VBx",
                kind: .library,
                license: "Apache-2.0",
                copyright: "Copyright 2021-2024 BUT Speech@FIT",
                source: "https://github.com/BUTSpeechFIT/VBx",
                licenseFile: "Apache-2.0",
                note: String(localized: "Teil von FluidAudio (Sprechererkennung).")
            ),
            Self(
                name: "fastcluster",
                kind: .library,
                license: "BSD-2-Clause",
                copyright: "© 2011 Daniel Müllner, © Google Inc.",
                source: "https://danifold.net/fastcluster.html",
                licenseFile: "fastcluster",
                note: String(localized: "Teil von FluidAudio (Sprechererkennung).")
            ),
            Self(
                name: "swift-transformers",
                kind: .library,
                license: "Apache-2.0",
                copyright: "Copyright 2022 Hugging Face SAS.",
                source: "https://github.com/huggingface/swift-transformers",
                licenseFile: "Apache-2.0"
            ),
            Self(
                name: "swift-huggingface",
                kind: .library,
                license: "Apache-2.0",
                copyright: "Copyright 2025 Hugging Face SAS.",
                source: "https://github.com/huggingface/swift-huggingface",
                licenseFile: "Apache-2.0"
            ),
            Self(
                name: "swift-jinja",
                kind: .library,
                license: "Apache-2.0",
                copyright: "Copyright 2022 Hugging Face SAS.",
                source: "https://github.com/huggingface/swift-jinja",
                licenseFile: "Apache-2.0"
            ),
            Self(
                name: "MLX Swift",
                kind: .library,
                license: "MIT",
                copyright: "Copyright (c) 2023 ml-explore, Apple Inc.",
                source: "https://github.com/ml-explore/mlx-swift",
                licenseFile: "mlx-swift",
                note: String(localized: "Führt geladene Sprachmodelle aus. Enthält Code unter weiteren freien Lizenzen, siehe Lizenztext.")
            ),
            Self(
                name: "MLX Swift LM",
                kind: .library,
                license: "MIT",
                copyright: "Copyright (c) 2024 ml-explore",
                source: "https://github.com/ml-explore/mlx-swift-lm",
                licenseFile: "mlx-swift-lm"
            ),
            Self(
                name: "XGrammar",
                kind: .library,
                license: "Apache-2.0",
                copyright: "Copyright (c) 2024 by XGrammar Contributors",
                source: "https://github.com/mlc-ai/xgrammar",
                licenseFile: "xgrammar",
                note: String(localized: "Teil von MLX Swift LM. Enthält Code unter weiteren freien Lizenzen, siehe Lizenztext.")
            ),
            Self(
                name: "EventSource",
                kind: .library,
                license: "MIT",
                copyright: "Copyright 2025 Mattt",
                source: "https://github.com/mattt/EventSource",
                licenseFile: "EventSource"
            ),
            Self(
                name: "yyjson",
                kind: .library,
                license: "MIT",
                copyright: "Copyright (c) 2020 YaoYuan",
                source: "https://github.com/ibireme/yyjson",
                licenseFile: "yyjson"
            ),
            Self(
                name: "Swift Crypto",
                kind: .library,
                license: "Apache-2.0",
                copyright: "Copyright 2019 The SwiftCrypto Project",
                source: "https://github.com/apple/swift-crypto",
                licenseFile: "Apache-2.0"
            ),
            Self(
                name: "Swift Collections",
                kind: .library,
                license: "Apache-2.0 with Runtime Library Exception",
                copyright: "Copyright Apple Inc. and the Swift project authors",
                source: "https://github.com/apple/swift-collections",
                licenseFile: "swift-collections"
            ),
            Self(
                name: "Swift Numerics",
                kind: .library,
                license: "Apache-2.0 with Runtime Library Exception",
                copyright: "Copyright Apple Inc. and the Swift project authors",
                source: "https://github.com/apple/swift-numerics",
                licenseFile: "swift-collections"
            ),
            Self(
                name: "Multilingual-E5-small",
                kind: .model,
                license: "MIT",
                copyright: "Copyright (c) Microsoft Corporation",
                source: "https://huggingface.co/intfloat/multilingual-e5-small",
                licenseFile: "multilingual-e5-small",
                note: String(localized: "Suche nach Bedeutung, in der App enthalten. Geändert: auf lateinische Schrift verkleinert, mit künstlichen Fragen nachtrainiert, in Core ML umgewandelt und auf 8 Bit quantisiert.")
            ),
            Self(
                name: "Whisper",
                kind: .model,
                license: "MIT",
                copyright: "Copyright (c) 2022 OpenAI; Core ML: argmax, inc.",
                source: "https://huggingface.co/argmaxinc/whisperkit-coreml",
                licenseLink: "https://github.com/openai/whisper/blob/main/LICENSE",
                note: String(localized: "Spracherkennung. Core-ML-Fassung der Whisper-Modelle von OpenAI.")
            ),
            Self(
                name: "Parakeet Ultra",
                kind: .model,
                license: "CC BY 4.0",
                copyright: "NVIDIA (parakeet-tdt-0.6b-v3), Moondream (Parakeet Ultra), Fluid Inference (Core ML)",
                source: "https://huggingface.co/FluidInference/parakeet-ultra-coreml",
                licenseLink: "https://creativecommons.org/licenses/by/4.0/",
                note: String(localized: "Spracherkennung. Geändert: Moondream hat NVIDIAs parakeet-tdt-0.6b-v3 nachtrainiert, Fluid Inference hat das Modell in Core ML umgewandelt und den Encoder auf 8 Bit quantisiert.")
            ),
            Self(
                name: "Speaker Diarization Community-1",
                kind: .model,
                license: "CC BY 4.0",
                copyright: "pyannote, WeSpeaker, BUT Speech@FIT (PLDA), Fluid Inference (Core ML)",
                source: "https://huggingface.co/FluidInference/speaker-diarization-coreml",
                licenseLink: "https://creativecommons.org/licenses/by/4.0/",
                note: String(localized: "Sprechererkennung. Geändert: Fluid Inference hat die Modelle von pyannote/speaker-diarization-community-1 in Core ML umgewandelt.")
            ),
            Self(
                name: "Qwen3",
                kind: .model,
                license: "Apache-2.0",
                copyright: "Copyright 2024 Alibaba Cloud",
                source: "https://huggingface.co/Qwen",
                licenseLink: "https://www.apache.org/licenses/LICENSE-2.0",
                note: String(localized: "Sprachmodell für Zusammenfassungen und Fragen. Geändert: ins MLX-Format umgewandelt und quantisiert.")
            ),
            Self(
                name: "Llama 3.2",
                kind: .model,
                license: "Llama 3.2 Community License",
                copyright: "Built with Llama. Llama 3.2 is licensed under the Llama 3.2 Community License, Copyright © Meta Platforms, Inc. All Rights Reserved.",
                source: "https://huggingface.co/meta-llama/Llama-3.2-3B-Instruct",
                licenseLink: "https://www.llama.com/llama3_2/license/",
                note: String(localized: "Sprachmodell für Zusammenfassungen und Fragen. Geändert: ins MLX-Format umgewandelt und quantisiert.")
            ),
            Self(
                name: "Gemma 4",
                kind: .model,
                license: "Apache-2.0",
                copyright: "Google DeepMind",
                source: "https://huggingface.co/google/gemma-4-E2B-it",
                licenseLink: "https://ai.google.dev/gemma/docs/gemma_4_license",
                note: String(localized: "Sprachmodell für Zusammenfassungen und Fragen. Geändert: ins MLX-Format umgewandelt und quantisiert.")
            ),
            Self(
                name: "Ternary Bonsai 2",
                kind: .model,
                license: "Apache-2.0",
                copyright: "PrismML",
                source: "https://huggingface.co/prism-ml",
                licenseLink: "https://www.apache.org/licenses/LICENSE-2.0",
                note: String(localized: "Sprachmodell für Zusammenfassungen und Fragen. Geändert: ins MLX-Format umgewandelt und quantisiert.")
            ),
        ]
    }
}

/// Settings → General → Licenses: the app's own license and everything it builds on.
struct LicensesView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink {
                    AcknowledgementView(entry: .app)
                } label: {
                    AcknowledgementRow(entry: .app)
                }
            } footer: {
                Text("NotifyAI ist Open Source unter der MIT-Lizenz.")
            }

            Section("Bibliotheken") {
                entries(of: .library)
            }

            Section {
                entries(of: .model)
            } header: {
                Text("Modelle")
            } footer: {
                Text("Nur das Modell der Suche ist in der App enthalten. Die anderen lädt NotifyAI erst, wenn du sie in den Einstellungen herunterlädst, direkt von Hugging Face.")
            }
        }
        .formStyle(.grouped)
        .settingsPage("Lizenzen")
    }

    private func entries(of kind: Acknowledgement.Kind) -> some View {
        ForEach(Acknowledgement.all.filter { $0.kind == kind }) { entry in
            NavigationLink {
                AcknowledgementView(entry: entry)
            } label: {
                AcknowledgementRow(entry: entry)
            }
        }
    }
}

private struct AcknowledgementRow: View {
    let entry: Acknowledgement

    var body: some View {
        LabeledContent {
            Text(verbatim: entry.license)
        } label: {
            Text(verbatim: entry.name)
        }
    }
}

/// One entry: copyright, links, what was changed and the full license text.
private struct AcknowledgementView: View {
    let entry: Acknowledgement

    var body: some View {
        Form {
            Section {
                LabeledContent("Lizenz") { Text(verbatim: entry.license) }
                Text(verbatim: entry.copyright)
                    .textSelection(.enabled)
                if let note = entry.note {
                    Text(note)
                        .foregroundStyle(.secondary)
                }
                if let url = URL(string: entry.source) {
                    Link("Quelle öffnen", destination: url)
                }
                if let link = entry.licenseLink, let url = URL(string: link) {
                    Link("Lizenz öffnen", destination: url)
                }
            }
            if let text = entry.licenseText {
                Section("Lizenztext") {
                    Text(verbatim: text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .settingsPage(verbatim: entry.name)
    }
}
