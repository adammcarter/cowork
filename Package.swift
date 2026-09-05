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
        // The command line: verbs and flags declared once, so the declaration
        // that parses a command is the one that describes it.
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.0"),
    ],
    targets: [
        // What the tools mean. Speaks plain Swift; cannot import MCP.
        .target(name: "CoworkKit",
                dependencies: [.product(name: "TOML", package: "swift-toml"),
                               .product(name: "ArgumentParser", package: "swift-argument-parser")]),
        // The wire one connection is served over, and nothing about what is
        // said on it. It exists as a target of its own because the transport is
        // the one piece of the daemon a test can drive without a binary, a
        // socket path or a session — and the write serialisation it exists to
        // guarantee is exactly the kind of claim that must be provable.
        .target(name: "CoworkWire",
                dependencies: ["CoworkKit",
                               .product(name: "MCP", package: "swift-sdk")]),
        // The thin MCP layer: schemas in, results out, nothing else.
        .executableTarget(name: "Cowork",
                          dependencies: ["CoworkKit", "CoworkWire",
                                         .product(name: "MCP", package: "swift-sdk"),
                                         .product(name: "ArgumentParser", package: "swift-argument-parser")]),
        .testTarget(name: "CoworkKitTests", dependencies: ["CoworkKit"]),
        .testTarget(name: "CoworkWireTests", dependencies: ["CoworkWire", "CoworkKit"]),
        // Drives the BUILT BINARY over real stdio. It imports nothing from
        // `Cowork`: the subject is the wire, and a test that reached inside
        // would stop being one.
        .testTarget(name: "CoworkTests", dependencies: ["Cowork"]),
    ]
)
