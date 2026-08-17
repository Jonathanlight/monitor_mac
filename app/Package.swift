// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorMac",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MonitorCore"),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
    ]
)
