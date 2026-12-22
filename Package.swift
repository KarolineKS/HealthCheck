// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "HealthCheck",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Runs the Doc's model inside the app (MLX, Apple Silicon only). See docs/DESENVOLVIMENTO.md.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.32.3")),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
        // Updates the app from the versions published on GitHub.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        .executableTarget(
            name: "HealthCheck",
            dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/HealthCheck",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .testTarget(name: "HealthCheckTests", dependencies: ["HealthCheck"]),
    ]
)
