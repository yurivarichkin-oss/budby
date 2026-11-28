// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Budby",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Budby",
            path: "Sources/Budby",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BudbyTests",
            dependencies: ["Budby"],
            path: "Tests/BudbyTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
