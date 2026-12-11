// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SiliconApple",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SiliconApple",
            path: "Sources/SiliconApple",
            resources: [.copy("Resources")]
        ),
    ]
)
