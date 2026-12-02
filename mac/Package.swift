// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Homeroom",
    platforms: [
        // macOS 14 keeps the dashboard's oklch()/color-mix() styling and the
        // login-item APIs in a supported WebKit/AppKit generation.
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
        .testTarget(
            name: "HomeroomCoreTests",
            dependencies: ["HomeroomCore"]
        )
    ],
    swiftLanguageVersions: [.v5]
)
