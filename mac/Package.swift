// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Homeroom",
    platforms: [
        // macOS 12 is the oldest whose WebKit (through Safari updates) draws the dashboard.
        .macOS(.v12)
    ],
    products: [
        .executable(name: "Homeroom", targets: ["Homeroom"])
    ],
    targets: [
        .target(name: "HomeroomCore"),
        .executableTarget(
            name: "Homeroom",
            dependencies: ["HomeroomCore"]
        ),
        .executableTarget(name: "FakeTeams", path: "Tests/FakeTeams"),
        .testTarget(
            name: "HomeroomCoreTests",
            dependencies: ["HomeroomCore"]
        )
    ],
    swiftLanguageVersions: [.v5]
)
