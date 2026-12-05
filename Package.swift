// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Twilight",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "Twilight", targets: ["Twilight"])
    ],
    targets: [
        .executableTarget(
            name: "Twilight",
            path: "Sources/Twilight",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("AppKit")
            ]
        )
    ]
)