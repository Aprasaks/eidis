// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EidisMac",
    platforms: [.macOS("15.0")],
    targets: [
        // 2026-12-12: Objective-C exception catcher (AVAudioEngine taps) — see EidisObjCGuard.h
        .target(name: "EidisObjCGuard", path: "Sources/EidisObjCGuard"),
        .executableTarget(name: "EidisMac", dependencies: ["EidisObjCGuard"], path: "Sources/EidisMac")
    ]
)
