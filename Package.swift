// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MakerWorldToPrusa",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "BridgeCore"),
        .executableTarget(name: "bridge-cli", dependencies: ["BridgeCore"]),
        .executableTarget(name: "MakerWorldToPrusa", dependencies: ["BridgeCore"]),
        .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore"]),
    ]
)
