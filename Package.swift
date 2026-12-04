// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DisplayBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "DisplayBar", path: "Sources/DisplayBar")
    ]
)
