// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Ember",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "EmberCore", targets: ["EmberCore"]),
        .executable(name: "Ember", targets: ["Ember"])
    ],
    targets: [
        .target(
            name: "EmberCore",
            path: "Sources/EmberCore"
        ),
        .executableTarget(
            name: "Ember",
            dependencies: ["EmberCore"],
            path: "Sources/Ember",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation")
            ]
        ),
        .testTarget(
            name: "EmberCoreTests",
            dependencies: ["EmberCore"],
            path: "Tests/EmberCoreTests"
        )
    ]
)
