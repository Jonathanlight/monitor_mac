// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "monitor-native", targets: ["monitor-native"]),
        .executable(name: "MonitorMac", targets: ["MonitorMac"]),
    ],
    dependencies: [
        // Mises a jour automatiques de l'application (appcast signe EdDSA).
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "MonitorCore"),
        .target(name: "MonitorApp", dependencies: ["MonitorCore"]),
        .executableTarget(name: "monitor-native", dependencies: ["MonitorCore"]),
        .executableTarget(name: "MonitorMac", dependencies: [
            "MonitorApp", "MonitorCore", .product(name: "Sparkle", package: "Sparkle"),
        ]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorAppTests", dependencies: ["MonitorApp", "MonitorCore"]),
    ]
)
