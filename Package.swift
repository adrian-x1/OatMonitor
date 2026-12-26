// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OatMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FanCore"),
        .target(name: "PowerUIBridge"),
        .executableTarget(name: "NuomiFanService", dependencies: ["FanCore"]),
        .executableTarget(name: "OatMonitor", dependencies: ["FanCore", "PowerUIBridge"]),
        .testTarget(name: "OatMonitorTests", dependencies: ["OatMonitor", "FanCore"])
    ]
)
