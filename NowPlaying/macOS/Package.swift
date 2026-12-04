// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RoonNowPlaying",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "RoonNowPlaying", targets: ["RoonNowPlaying"])],
    dependencies: [.package(name: "RoonAPI", path: "../..")],
    targets: [
        .executableTarget(name: "RoonNowPlaying", dependencies: [.product(name: "RoonAPI", package: "RoonAPI")]),
        .testTarget(name: "RoonNowPlayingTests", dependencies: ["RoonNowPlaying", .product(name: "RoonAPI", package: "RoonAPI")])
    ],
    swiftLanguageModes: [.v6]
)
