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
        .executableTarget(
            name: "MoneFinder",
            linkerSettings: [
                // appex 必须以 NSExtensionMain 为入口，否则 pkd 启动后立即退出。
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])
            ]
        ),
        .testTarget(name: "MoneCoreTests", dependencies: ["MoneCore"])
    ]
)
