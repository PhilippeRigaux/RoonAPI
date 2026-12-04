// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RoonAPI",
    platforms: [.macOS(.v13)],
    products: [.library(name: "RoonAPI", targets: ["RoonAPI"])],
    targets: [
        .target(
            name: "CRoonDiscovery",
            linkerSettings: [
                .linkedLibrary("ws2_32", .when(platforms: [.windows])),
                .linkedLibrary("iphlpapi", .when(platforms: [.windows]))
            ]
        ),
        .target(name: "RoonAPI", dependencies: ["CRoonDiscovery"]),
        .testTarget(name: "RoonAPITests", dependencies: ["RoonAPI"])
    ],
    swiftLanguageModes: [.v6]
)
