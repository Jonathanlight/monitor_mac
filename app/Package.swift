// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "monitor-native", targets: ["monitor-native"]),
        .executable(name: "MonitorMac", targets: ["MonitorMac"]),
    ],
    targets: [
        .target(name: "MonitorCore"),
        .target(name: "MonitorApp", dependencies: ["MonitorCore"]),
        .executableTarget(name: "monitor-native", dependencies: ["MonitorCore"]),
        .executableTarget(name: "MonitorMac", dependencies: ["MonitorApp", "MonitorCore"]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorAppTests", dependencies: ["MonitorApp", "MonitorCore"]),
    ]
)
