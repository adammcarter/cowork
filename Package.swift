// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "cowork",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "cowork", targets: ["Cowork"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git",
                 .upToNextMinor(from: "0.12.1")),
        // The configuration format, read by somebody who reads TOML for a
        // living. The legacy repo hand-rolled its own to avoid a dependency;
        // see decisions-to-audit for why that was reversed here.
        .package(url: "https://github.com/mattt/swift-toml.git", from: "2.0.0"),
    ],
    targets: [
        // What the tools mean. Speaks plain Swift; cannot import MCP.
        .target(name: "CoworkKit",
                dependencies: [.product(name: "TOML", package: "swift-toml")]),
        // The thin MCP layer: schemas in, results out, nothing else.
        .executableTarget(name: "Cowork",
                          dependencies: ["CoworkKit",
                                         .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "CoworkKitTests", dependencies: ["CoworkKit"]),
        // Drives the BUILT BINARY over real stdio. It imports nothing from
        // `Cowork`: the subject is the wire, and a test that reached inside
        // would stop being one.
        .testTarget(name: "CoworkTests", dependencies: ["Cowork"]),
    ]
)
