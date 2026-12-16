// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Wend",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WendCore", targets: ["WendCore"]),
        .executable(name: "wend", targets: ["wend"]),
        .executable(name: "WendApp", targets: ["WendApp"]),
    ],
    targets: [
        .target(name: "WendCore", path: "Sources/WendCore"),
        .executableTarget(name: "wend", dependencies: ["WendCore"], path: "Sources/wend"),
        .executableTarget(name: "WendApp", dependencies: ["WendCore"], path: "Sources/WendApp"),
        .testTarget(name: "WendCoreTests", dependencies: ["WendCore"], path: "Tests/WendCoreTests",
                    resources: [.copy("Fixtures")]),
    ]
)
