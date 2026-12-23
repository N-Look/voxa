// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FlowLocal",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "FlowLocal"),
        .testTarget(name: "FlowLocalTests", dependencies: ["FlowLocal"])
    ],
    swiftLanguageModes: [.v5]
)
