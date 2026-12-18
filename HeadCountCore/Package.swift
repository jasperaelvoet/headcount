// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HeadCountCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "HeadCountCore", targets: ["HeadCountCore"])],
    targets: [
        .target(name: "HeadCountCore"),
        .executableTarget(name: "aligner", dependencies: ["HeadCountCore"]),
        .executableTarget(name: "simulate", dependencies: ["HeadCountCore"]),
        .testTarget(name: "HeadCountCoreTests", dependencies: ["HeadCountCore"]),
    ]
)
