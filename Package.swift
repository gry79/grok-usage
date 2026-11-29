// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GrokUsage",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "GrokUsageCore", targets: ["GrokUsageCore"]),
        .executable(name: "GrokUsage", targets: ["GrokUsage"]),
    ],
    targets: [
        .target(name: "GrokUsageCore"),
        .executableTarget(
            name: "GrokUsage",
            dependencies: ["GrokUsageCore"],
            resources: [
                .copy("Resources"),
            ]
        ),
        .testTarget(
            name: "GrokUsageCoreTests",
            dependencies: ["GrokUsageCore"]
        ),
    ]
)
