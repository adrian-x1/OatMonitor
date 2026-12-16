// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OatMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FanCore"),
        .executableTarget(name: "NuomiFanService", dependencies: ["FanCore"]),
        .executableTarget(name: "OatMonitor", dependencies: ["FanCore"]),
        .testTarget(name: "OatMonitorTests", dependencies: ["OatMonitor", "FanCore"])
    ]
)
