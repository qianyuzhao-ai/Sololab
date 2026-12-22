// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sololab",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS("27.0")],
    targets: [
        .binaryTarget(name: "sololab_coreFFI", path: "Generated/sololab_coreFFI.xcframework"),
        .target(name: "SololabCore", dependencies: ["sololab_coreFFI"], path: "Generated/Bindings"),
        .executableTarget(name: "Sololab", dependencies: ["SololabCore"], path: "Sources"),
        .testTarget(name: "SololabTests", dependencies: ["Sololab"])
    ]
)
