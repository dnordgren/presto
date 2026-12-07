// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Presto",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "ExpanderCore", targets: ["ExpanderCore"]),
        .executable(name: "Presto", targets: ["Presto"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.3"),
    ],
    targets: [
        .target(
            name: "ExpanderCore",
            dependencies: [
                .product(name: "Yams", package: "Yams"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .executableTarget(
            name: "Presto",
            dependencies: ["ExpanderCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .executableTarget(
            name: "soak",
            dependencies: ["ExpanderCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .testTarget(
            name: "ExpanderCoreTests",
            dependencies: ["ExpanderCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
    ]
)
