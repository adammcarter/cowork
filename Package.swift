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
        // What the tools mean. Speaks plain Swift; cannot import MCP.
        .target(name: "CoworkKit"),
        // The thin MCP layer: schemas in, results out, nothing else.
        .executableTarget(name: "cowork",
                          dependencies: ["CoworkKit",
                                         .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "CoworkKitTests", dependencies: ["CoworkKit"]),
        // Drives the BUILT BINARY over real stdio. It imports nothing from
        // `cowork`: the subject is the wire, and a test that reached inside
        // would stop being one.
        .testTarget(name: "coworkTests", dependencies: ["cowork"]),
    ]
)
