// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DimmelaCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DimmelaCore", targets: ["DimmelaCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/mameli/TranscriptCore.git", from: "0.1.1"),
    ],
    targets: [
        .target(name: "DimmelaCore", dependencies: ["TranscriptCore"]),
        .testTarget(name: "DimmelaCoreTests", dependencies: ["DimmelaCore"]),
    ]
)
