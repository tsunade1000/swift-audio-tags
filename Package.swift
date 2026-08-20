// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "swift-audio-tags",
    platforms: [
        .macOS(.v10_15), .iOS(.v13), .tvOS(.v13), .watchOS(.v6)
    ],
    products: [
        .library(name: "AudioTags", targets: ["AudioTags"])
    ],
    targets: [
        .target(name: "AudioTags"),
        .testTarget(name: "AudioTagsTests", dependencies: ["AudioTags"])
    ]
)
