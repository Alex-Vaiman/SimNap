// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SimNapHost",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .library(name: "SimulatorNetworkHostCore", targets: ["SimulatorNetworkHostCore"]),
        .executable(name: "simnap", targets: ["simnap"]),
        .executable(name: "simulator-network-menubar", targets: ["simulator-network-menubar"])
    ],
    dependencies: [
        .package(name: "SimNap", path: ".."),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0")
    ],
    targets: [
        .target(
            name: "SimulatorNetworkHostCore",
            dependencies: [
                .product(name: "SimulatorNetworkCore", package: "SimNap")
            ]
        ),
        .target(
            name: "SimulatorPushHostCore",
            dependencies: [
                "SimulatorNetworkHostCore",
                .product(name: "SimulatorPushCore", package: "SimNap")
            ]
        ),
        .testTarget(
            name: "SimulatorPushHostCoreTests",
            dependencies: [
                "SimulatorPushHostCore",
                .product(name: "SimulatorPushCore", package: "SimNap")
            ]
        ),
        .executableTarget(
            name: "simnap",
            dependencies: [
                "SimulatorNetworkHostCore",
                "SimulatorPushHostCore",
                .product(name: "SimulatorNetworkCore", package: "SimNap"),
                .product(name: "SimulatorPushCore", package: "SimNap"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        .executableTarget(
            name: "simulator-network-menubar",
            dependencies: [
                "SimulatorNetworkHostCore",
                "SimulatorPushHostCore",
                .product(name: "SimulatorNetworkCore", package: "SimNap")
            ]
        )
    ]
)
