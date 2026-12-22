// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacBridge",
    platforms: [.macOS(.v15)],      // keeps the window exactly as it was drawn in 1.0.0. Info.plist says which macOS it needs
    targets: [
        .target(name: "Bridge"),
        .executableTarget(name: "MacBridge", dependencies: ["Bridge"]),
        .testTarget(name: "BridgeTests", dependencies: ["Bridge"]),
    ]
)
