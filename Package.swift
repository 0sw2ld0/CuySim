// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CuySim",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CuySimCore", targets: ["CuySimCore"]),
        .executable(name: "CuySimApp", targets: ["CuySimApp"]),
        .executable(name: "cuysim-cli", targets: ["cuysim-cli"]),
    ],
    targets: [
        .target(name: "SimulatorScreen"),
        .target(name: "CuySimCore", dependencies: ["SimulatorScreen"]),
        .executableTarget(name: "CuySimApp", dependencies: ["CuySimCore"]),
        .executableTarget(name: "cuysim-cli", dependencies: ["CuySimCore"]),
        .testTarget(name: "CuySimCoreTests", dependencies: ["CuySimCore"]),
    ]
)
