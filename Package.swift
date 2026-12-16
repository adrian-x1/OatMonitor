// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OatMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "OatMonitor"),
        .testTarget(name: "OatMonitorTests", dependencies: ["OatMonitor"])
    ]
)
