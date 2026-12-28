// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JumpAnywhere",
    platforms: [.macOS("15.2")],
    targets: [
        // Pure logic. No screen, no permissions: everything here is unit tested.
        .target(name: "JumpCore"),
        // Accessibility, OCR, overlay, keys and clicks.
        .target(name: "JumpKit", dependencies: ["JumpCore"]),
        // The menu bar app.
        .executableTarget(name: "JumpAnywhere", dependencies: ["JumpKit"]),
        // Developer tool: scans, timings, proof pictures, test window. Not in the .app.
        .executableTarget(name: "jumpctl", dependencies: ["JumpKit"]),
        .testTarget(name: "JumpCoreTests", dependencies: ["JumpCore"]),
    ],
    swiftLanguageModes: [.v5]
)
