// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sololab",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Sololab", targets: ["Sololab"])
    ],
    targets: [
        .executableTarget(
            name: "Sololab",
            path: "Sources/Sololab",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
