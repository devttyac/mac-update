// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MacUpdate",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MacUpdateCore",
            targets: ["MacUpdateCore"]
        ),
        .executable(
            name: "MacUpdate",
            targets: ["MacUpdate"]
        )
    ],
    targets: [
        .target(
            name: "MacUpdateCore"
        ),
        .executableTarget(
            name: "MacUpdate",
            dependencies: ["MacUpdateCore"]
        ),
        .executableTarget(
            name: "MacUpdateTests",
            dependencies: ["MacUpdateCore"],
            path: "Tests/MacUpdateCoreTests"
        )
    ]
)
