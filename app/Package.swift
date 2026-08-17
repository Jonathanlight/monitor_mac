// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "monitor-native", targets: ["monitor-native"]),
    ],
    targets: [
        .target(name: "MonitorCore"),
        .target(name: "MonitorApp", dependencies: ["MonitorCore"]),
        .executableTarget(name: "monitor-native", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorAppTests", dependencies: ["MonitorApp"]),
    ]
)
