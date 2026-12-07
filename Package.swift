// swift-tools-version: 6.2
import PackageDescription

// GladeKit: shared logic for the Glade macOS app and the glade-harness CLI.
// Module boundaries enforce privacy rules (see DESIGN.md,
// "Module dependencies"): GladeAnonymize and GladeImport handle raw text and
// therefore must NOT depend on GladeShared, so they cannot create SharedText.

let strict: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .unsafeFlags(["-warnings-as-errors"], .when(configuration: .debug)),
]

let package = Package(
    name: "GladeKit",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [
        .library(name: "GladeStore", targets: ["GladeStore"]),
        .library(name: "GladeShared", targets: ["GladeShared"]),
        .library(name: "GladeModels", targets: ["GladeModels"]),
        .library(name: "GladeAnonymize", targets: ["GladeAnonymize"]),
        .library(name: "GladeImport", targets: ["GladeImport"]),
        .library(name: "GladeCodebook", targets: ["GladeCodebook"]),
        .library(name: "GladeEmbeddings", targets: ["GladeEmbeddings"]),
        .library(name: "GladeAssistant", targets: ["GladeAssistant"]),
        .library(name: "GladeCollab", targets: ["GladeCollab"]),
        .library(name: "GladeTestSupport", targets: ["GladeTestSupport"]),
        .executable(name: "glade-harness", targets: ["glade-harness"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        // Offline speaker diarization (pyannote Community-1 + WeSpeaker + VBx, Core ML).
        // Used only by GladeImport, with models bundled; never asked to download.
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.9.1"),
    ],
    targets: [
        .target(name: "GladeStore", swiftSettings: strict),
        .target(name: "GladeShared", dependencies: ["GladeStore"], swiftSettings: strict),
        .target(name: "GladeModels", dependencies: ["GladeShared"], swiftSettings: strict),
        .target(name: "GladeAnonymize", dependencies: ["GladeStore", "GladeModels"], swiftSettings: strict),
        .target(
            name: "GladeImport",
            dependencies: ["GladeStore", .product(name: "FluidAudio", package: "FluidAudio")],
            resources: [.copy("Resources/DiarizationModels")],
            swiftSettings: strict),
        .target(name: "GladeCodebook", dependencies: ["GladeStore"], swiftSettings: strict),
        .target(name: "GladeEmbeddings", dependencies: ["GladeStore"], swiftSettings: strict),
        .target(
            name: "GladeAssistant",
            dependencies: ["GladeShared", "GladeModels", "GladeCodebook", "GladeEmbeddings"],
            swiftSettings: strict),
        .target(name: "GladeCollab", dependencies: ["GladeStore", "GladeCodebook"], swiftSettings: strict),
        .target(name: "GladeTestSupport", dependencies: ["GladeModels", "GladeStore"], swiftSettings: strict),
        .executableTarget(
            name: "glade-harness",
            dependencies: [
                "GladeStore", "GladeShared", "GladeModels", "GladeAnonymize", "GladeImport",
                "GladeCodebook", "GladeEmbeddings", "GladeAssistant", "GladeCollab", "GladeTestSupport",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]),

        .testTarget(name: "GladeStoreTests", dependencies: ["GladeStore", "GladeTestSupport"], swiftSettings: strict),
        .testTarget(name: "GladeSharedTests", dependencies: ["GladeShared", "GladeTestSupport"], swiftSettings: strict),
        .testTarget(
            name: "GladeModelsTests", dependencies: ["GladeModels", "GladeTestSupport"],
            swiftSettings: strict),
        .testTarget(
            name: "GladeAnonymizeTests", dependencies: ["GladeAnonymize", "GladeTestSupport"],
            swiftSettings: strict),
        .testTarget(name: "GladeImportTests", dependencies: ["GladeImport", "GladeTestSupport"], swiftSettings: strict),
        .testTarget(
            name: "GladeCodebookTests", dependencies: ["GladeCodebook", "GladeTestSupport"],
            swiftSettings: strict),
        .testTarget(
            name: "GladeEmbeddingsTests", dependencies: ["GladeEmbeddings", "GladeTestSupport"],
            swiftSettings: strict),
        .testTarget(
            name: "GladeAssistantTests", dependencies: ["GladeAssistant", "GladeTestSupport"],
            swiftSettings: strict),
        .testTarget(name: "GladeCollabTests", dependencies: ["GladeCollab", "GladeTestSupport"], swiftSettings: strict),
    ]
)
