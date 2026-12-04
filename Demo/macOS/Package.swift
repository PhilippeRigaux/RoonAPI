// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RoonDemo",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "RoonDemo", targets: ["RoonDemo"])],
    dependencies: [.package(name: "RoonAPI", path: "../..")],
    targets: [
        .executableTarget(name: "RoonDemo", dependencies: [.product(name: "RoonAPI", package: "RoonAPI")]),
        .testTarget(name: "RoonDemoTests", dependencies: ["RoonDemo", .product(name: "RoonAPI", package: "RoonAPI")])
    ],
    swiftLanguageModes: [.v6]
)
