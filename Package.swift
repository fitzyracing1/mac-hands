// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "mac-hands",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "machands", targets: ["machands"]),
    ],
    targets: [
        // Pure-Swift logic (argument parsing, key chords, coordinate math).
        // Builds and tests on Linux too.
        .target(name: "MacHandsCore"),
        // macOS-only glue: CGEvent, ScreenCaptureKit, AppKit, Accessibility.
        .executableTarget(name: "machands", dependencies: ["MacHandsCore"]),
        .testTarget(name: "MacHandsCoreTests", dependencies: ["MacHandsCore"]),
    ]
)
