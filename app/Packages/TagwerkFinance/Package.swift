// swift-tools-version: 6.0
import PackageDescription

// Pure calculation logic of the finance module: Foundation only, no dependency on other packages, no UI text, no resources.
let package = Package(
    name: "TagwerkFinance",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "TagwerkFinance", targets: ["TagwerkFinance"])
    ],
    targets: [
        .target(name: "TagwerkFinance"),
        .testTarget(name: "TagwerkFinanceTests", dependencies: ["TagwerkFinance"])
    ]
)
