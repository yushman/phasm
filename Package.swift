// swift-tools-version: 6.0
import PackageDescription

// SwiftPM package manifest for Phasm.

let package = Package(
    name: "Phasm",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "PhasmCore",
            targets: ["PhasmCore"]
        ),
        .executable(
            name: "PhasmApp",
            targets: ["PhasmApp"]
        ),
        .executable(
            name: "phasm",
            targets: ["PhasmCLI"]
        ),
    ],
    dependencies: [
        .package(path: "Vendor/libghostty-spm"),
        .package(url: "https://github.com/krzyzanowskim/STTextView.git", from: "2.4.1"),
        .package(url: "https://github.com/fayazara/shiki-swift.git", from: "0.1.2"),
    ],
    targets: [
        .target(
            name: "PhasmCore",
            exclude: ["AGENTS.md"]
        ),
        .executableTarget(
            name: "PhasmApp",
            dependencies: [
                "PhasmCore",
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
                .product(name: "STTextView", package: "STTextView"),
                .product(name: "ShikiCore", package: "shiki-swift"),
            ],
            exclude: ["AGENTS.md"],
            resources: [
                .copy("Resources"),
            ]
        ),
        .executableTarget(
            name: "PhasmCLI",
            dependencies: ["PhasmCore"],
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "PhasmCoreTests",
            dependencies: ["PhasmCore"]
        ),
        .testTarget(
            name: "PhasmGhosttyTests",
            dependencies: [
                .product(name: "GhosttyKit", package: "libghostty-spm"),
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
            ]
        ),
    ]
)
