// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NotetakerKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "NotetakerKit", targets: ["NotetakerKit"])
    ],
    targets: [
        .target(name: "NotetakerKit")
    ]
)
