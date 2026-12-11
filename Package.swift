// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Mone",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Mone", targets: ["Mone"]),
        .library(name: "MoneCore", targets: ["MoneCore"])
    ],
    targets: [
        .target(name: "MoneCore"),
        .executableTarget(name: "Mone", dependencies: ["MoneCore"]),
        .testTarget(name: "MoneCoreTests", dependencies: ["MoneCore"])
    ]
)
