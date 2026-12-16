// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Homeroom",
    platforms: [
        .macOS(.v14)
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
