// swift-tools-version: 6.2
//
// Generates the synthetic training corpus for the search (ml/README.md) with Apple's
// on-device language model. Nothing leaves the Mac.
//
//   cd ml/datagen && swift run -c release synthetic-corpus ../../NotifyAITests/SyntheticTrainingCorpus.json

import PackageDescription

let package = Package(
    name: "SyntheticCorpus",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "synthetic-corpus", path: "Sources/SyntheticCorpus"),
    ],
    swiftLanguageModes: [.v6]
)
