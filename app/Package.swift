// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sololab",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(name: "Sololab", path: "Sources"),
        .testTarget(name: "SololabTests", dependencies: ["Sololab"])
    ]
)
