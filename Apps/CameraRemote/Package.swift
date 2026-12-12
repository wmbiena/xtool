// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "CameraRemote",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // The iPhone / iPad app. xtool packages this library product into an .app bundle.
        .library(
            name: "CameraRemote",
            targets: ["CameraRemote"]
        ),
        // The Mac app. Build it with `scripts/make-mac-app.sh` (or `swift run CameraRemoteMac`).
        .executable(
            name: "CameraRemoteMac",
            targets: ["CameraRemoteMac"]
        ),
    ],
    targets: [
        // Camera protocols and transports: Canon CCAPI (Wi-Fi), PTP (USB) and the BLE remote protocol.
        .target(name: "CameraKit"),
        // Shared SwiftUI interface and session logic for all platforms.
        .target(
            name: "CameraRemoteUI",
            dependencies: ["CameraKit"]
        ),
        .target(
            name: "CameraRemote",
            dependencies: ["CameraRemoteUI"]
        ),
        .executableTarget(
            name: "CameraRemoteMac",
            dependencies: ["CameraRemoteUI"]
        ),
        .testTarget(
            name: "CameraKitTests",
            dependencies: ["CameraKit"]
        ),
    ]
)
