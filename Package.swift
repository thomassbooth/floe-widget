// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FloeWidget",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FloeWidgetCore"),
        .executableTarget(name: "FloeWidget", dependencies: ["FloeWidgetCore"]),
        .testTarget(name: "FloeWidgetCoreTests", dependencies: ["FloeWidgetCore"]),
    ]
)
