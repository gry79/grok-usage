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
    dependencies: [
        // Latest stable Sparkle 2.x. 2.11.0 is still a beta, so the pin stays on 2.10.1.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "GrokUsageCore"),
        .executableTarget(
            name: "GrokUsage",
            dependencies: [
                "GrokUsageCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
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
