// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "HackerTubePackages",
    defaultLocalization: "en",
    platforms: [.tvOS(.v18), .iOS(.v18), .macOS(.v15)],
    products: [
        .library(
            name: "VideoPlayback",
            targets: ["VideoPlayback"]
        ),
        .library(
            name: "MediaCCCApi",
            targets: ["MediaCCCApi"]
        ),
    ],
    targets: [
        .target(
            name: "MediaCCCApi",
            resources: [
                .process("Resources/Localizable.xcstrings")
            ]
        ),
        .target(name: "VideoPlayback"),
        .testTarget(name: "VideoPlaybackTests", dependencies: ["VideoPlayback"]),
    ]
)
