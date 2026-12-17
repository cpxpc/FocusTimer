// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusTimer",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FocusCore"),
        .executableTarget(name: "FocusTimer", dependencies: ["FocusCore"]),
        .testTarget(name: "FocusCoreTests", dependencies: ["FocusCore"]),
    ]
)
