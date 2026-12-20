// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "RemotHP",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RemotHP", targets: ["RemotHP"])
    ],
    targets: [
        .executableTarget(
            name: "RemotHP",
            path: "Sources/RemotHP",
            resources: [
                .copy("Resources/scrcpy-server-v3.1")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("QuartzCore")
            ]
        ),
        .testTarget(
            name: "RemotHPTests",
            dependencies: ["RemotHP"],
            path: "Tests/RemotHPTests"
        )
    ]
)
