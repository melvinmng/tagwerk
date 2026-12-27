// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TagwerkTelemetry",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [.library(name: "TagwerkTelemetry", targets: ["TagwerkTelemetry"])],
    targets: [
        .target(name: "TagwerkTelemetry"),
        .testTarget(name: "TagwerkTelemetryTests", dependencies: ["TagwerkTelemetry"],
                    resources: [.copy("Fixtures")])
    ]
)
