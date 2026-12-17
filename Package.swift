// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Gaze",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "GazeCore", targets: ["GazeCore"]),
        .executable(name: "Gaze", targets: ["Gaze"])
    ],
    targets: [
        .target(
            name: "GazeCore",
            path: "Sources/GazeCore"
        ),
        .executableTarget(
            name: "Gaze",
            dependencies: ["GazeCore"],
            path: "Sources/Gaze",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Vision"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Network"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "GazeCoreTests",
            dependencies: ["GazeCore"],
            path: "Tests/GazeCoreTests"
        )
    ]
)
