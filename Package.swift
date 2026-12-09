// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Panelpair",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Panelpair", path: "Sources/Panelpair"),
        .testTarget(name: "PanelpairTests", dependencies: ["Panelpair"], path: "Tests/PanelpairTests")
    ]
)
