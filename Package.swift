// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Pulso",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Pulso",
            path: "Sources/Pulso",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(name: "PulsoTests", dependencies: ["Pulso"]),
    ]
)
