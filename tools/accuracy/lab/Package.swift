// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "lab",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../../HeadCountCore")],
    targets: [.executableTarget(name: "lab", dependencies: [.product(name: "HeadCountCore", package: "HeadCountCore")],
                                swiftSettings: [.swiftLanguageMode(.v5)])]
)
