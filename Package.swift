// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Glint",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "GlintCore",
            targets: ["GlintCore"]
        ),
        .executable(
            name: "Glint",
            targets: ["Glint"]
        )
    ],
    targets: [
        .target(
            name: "GlintCore",
            path: "Sources/GlintCore"
        ),
        .executableTarget(
            name: "Glint",
            dependencies: ["GlintCore"],
            path: "Sources/Glint"
        ),
        .testTarget(
            name: "GlintTests",
            dependencies: ["GlintCore"],
            path: "Tests/GlintTests"
        )
    ]
)
