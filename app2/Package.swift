// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ARM64Core",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
    ],
    products: [
        .library(name: "ARM64Core", targets: ["ARM64Core"]),
    ],
    targets: [
        .target(
            name: "ARM64Core",
            path: "Sources/ARM64Core"
        ),
        .testTarget(
            name: "ARM64CoreTests",
            dependencies: ["ARM64Core"],
            path: "Tests/ARM64CoreTests"
        ),
    ]
)
