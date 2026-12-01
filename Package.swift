// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LidRelay",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LidRelayCore"),
        .executableTarget(name: "LidRelay", dependencies: ["LidRelayCore"]),
        .testTarget(name: "LidRelayCoreTests", dependencies: ["LidRelayCore"]),
    ]
)
