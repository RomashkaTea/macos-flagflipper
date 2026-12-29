// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "macos-flagflipper",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "FlagFlipperCore",
            targets: ["FlagFlipperCore"]
        ),
        .executable(
            name: "FlagFlipperApp",
            targets: ["FlagFlipperApp"]
        )
    ],
    targets: [
        .target(
            name: "FlagFlipperCore",
            path: "Sources/FlagFlipperCore"
        ),
        .executableTarget(
            name: "FlagFlipperApp",
            dependencies: ["FlagFlipperCore"],
            path: "Sources/FlagFlipperApp"
        ),
        .testTarget(
            name: "FlagFlipperCoreTests",
            dependencies: ["FlagFlipperCore"],
            path: "Tests/FlagFlipperCoreTests"
        )
    ]
)
