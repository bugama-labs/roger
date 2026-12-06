// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Roger",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/airbnb/lottie-spm", from: "4.5.2")
    ],
    targets: [
        .executableTarget(
            name: "Roger",
            dependencies: [.product(name: "Lottie", package: "lottie-spm")],
            path: "Sources/Roger",
            swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
