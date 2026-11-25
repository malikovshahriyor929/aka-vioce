// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "VoicePilotMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "VoicePilotMac", targets: ["VoicePilotMac"])
    ],
    targets: [
        .executableTarget(
            name: "VoicePilotMac",
            path: "Sources/VoicePilotMac",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision")
            ]
        ),
        .testTarget(
            name: "VoicePilotMacTests",
            dependencies: ["VoicePilotMac"],
            path: "Tests/VoicePilotMacTests"
        )
    ]
)
