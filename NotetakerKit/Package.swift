// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NotetakerKit",
    platforms: [
        .iOS("26.0"),
        .macOS("26.0")
    ],
    products: [
        .library(name: "NotetakerKit", targets: ["NotetakerKit"]),
        // Tiny standalone product so the widget extension can share the
        // Live Activity attributes without linking the whole app stack
        // (WhisperKit/FluidAudio) into an extension.
        .library(name: "NotetakerActivityKit", targets: ["NotetakerActivityKit"])
    ],
    dependencies: [
        // On-device speaker diarization (CoreML/ANE). Network policy: its
        // only permitted network access is the one-time model download from
        // Hugging Face — see docs/NETWORK_AUDIT.md.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.15.5")
    ],
    targets: [
        .target(
            name: "NotetakerKit",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                "NotetakerActivityKit"
            ]
        ),
        .target(name: "NotetakerActivityKit")
    ]
)
