// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacBridge",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "Bridge"),
        .executableTarget(name: "MacBridge", dependencies: ["Bridge"]),
        .testTarget(name: "BridgeTests", dependencies: ["Bridge"]),
    ]
)
