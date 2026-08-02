// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "cowork",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "cowork", targets: ["cowork"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git",
                 .upToNextMinor(from: "0.12.1")),
    ],
    targets: [
        .executableTarget(name: "cowork",
                          dependencies: [.product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "coworkTests", dependencies: ["cowork"]),
    ]
)
