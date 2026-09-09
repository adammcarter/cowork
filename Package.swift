// swift-tools-version: 6.2
import PackageDescription

/// A warning is an error, in every target, from the first line. A warning that
/// is allowed to stand teaches everyone to stop reading them, and then the one
/// that mattered is lost in the noise.
let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
]

/// The executable composes protocol-oriented modules with downward dependencies.
let package = Package(
  name: "cowork",
  platforms: [
    .macOS(.v15),
  ],
  products: [
    .executable(name: "cowork", targets: [
      "Cowork",
    ]),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.0"),
    // The one TOML reader, behind DocumentReading; nothing else imports it.
    .package(url: "https://github.com/mattt/swift-toml.git", from: "2.0.0"),
  ],
  targets: [
    // The executable entry point.
    .executableTarget(
      name: "Cowork",
      dependencies: [
        "CoworkCLI",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: strict,
    ),
    // The command verbs and their composition.
    .target(
      name: "CoworkCLI",
      dependencies: [
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkFiles",
        "CoworkRecords",
        "CoworkRegistry",
        "CoworkWorkers",
        "CoworkConfig",
        "CoworkBackends",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: strict,
    ),
    // Acceptance of the executable and command verbs.
    .testTarget(
      name: "CoworkBinaryTests",
      dependencies: [
        "CoworkCLI",
        "TestSupport",
      ],
      exclude: [
        "journey.py",
      ],
      swiftSettings: strict,
    ),

    // Shared file operations without higher-module dependencies.
    .target(name: "CoworkFiles", path: "Sources/CoworkFiles", swiftSettings: strict),

    // The engine. Config is first because everything above it reads it.
    // Typed configuration and versioned loading.
    .target(
      name: "CoworkConfig",
      dependencies: [
        "CoworkFiles",
        .product(name: "TOML", package: "swift-toml"),
      ],
      path: "Sources/CoworkConfig",
      swiftSettings: strict,
    ),
    // Acceptance of configuration shape and loading.
    .testTarget(
      name: "CoworkConfigTests",
      dependencies: [
        "CoworkConfig",
        "CoworkWorkers",
        "TestSupport",
      ],
      path: "Tests/CoworkConfigTests",
      // Real files, one case each: valid/, malformed/, invalid/ with the
      // refusal paths each earns beside it.
      resources: [
        .copy("Fixtures"),
      ],
      swiftSettings: strict,
    ),

    // Durable dispatch records and retained output.
    .target(
      name: "CoworkRecords",
      dependencies: [
        "CoworkFiles",
      ],
      path: "Sources/CoworkRecords",
      swiftSettings: strict,
    ),
    // Acceptance of durable records and output.
    .testTarget(
      name: "CoworkRecordsTests",
      dependencies: [
        "CoworkRecords",
        "TestSupport",
      ],
      path: "Tests/CoworkRecordsTests",
      swiftSettings: strict,
    ),

    // Launch, watch and settle one dispatch.
    .target(
      name: "CoworkWorkers",
      dependencies: [
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkTransport",
      ],
      path: "Sources/CoworkWorkers",
      swiftSettings: strict,
    ),
    // Acceptance of worker execution and settlement.
    .testTarget(
      name: "CoworkWorkersTests",
      dependencies: [
        "CoworkWorkers",
        "TestSupport",
      ],
      path: "Tests/CoworkWorkersTests",
      resources: [
        .copy("Fixtures"),
      ],
      swiftSettings: strict,
    ),

    // Probe and describe configured backend capabilities.
    .target(
      name: "CoworkBackends",
      dependencies: [
        "CoworkConfig",
        "CoworkWorkers",
      ],
      path: "Sources/CoworkBackends",
      swiftSettings: strict,
    ),
    // Acceptance of configured backend probes.
    .testTarget(
      name: "CoworkBackendsTests",
      dependencies: [
        "CoworkToolKit",
        "CoworkBackends",
        "TestSupport",
      ],
      path: "Tests/CoworkBackendsTests",
      swiftSettings: strict,
    ),

    // What one cowork holds about the dispatches it is responsible for. Waiting
    // is the first piece: a suspension fed by the settlement path in Workers.
    // Hold many dispatches and observe their settlement.
    .target(
      name: "CoworkRegistry",
      dependencies: [
        "CoworkRecords",
        "CoworkWorkers",
      ],
      path: "Sources/CoworkRegistry",
      swiftSettings: strict,
    ),
    // Acceptance of dispatch registry operations.
    .testTarget(
      name: "CoworkRegistryTests",
      dependencies: [
        "CoworkRegistry",
        "CoworkRecords",
        "CoworkWorkers",
        "TestSupport",
      ],
      path: "Tests/CoworkRegistryTests",
      swiftSettings: strict,
    ),

    // Byte channels, framing, sockets, readiness and process identity.
    .target(
      name: "CoworkTransport",
      dependencies: [
        "CoworkFiles",
      ],
      swiftSettings: strict,
    ),

    // Configuration reload, session admission and dispatch service.
    .target(
      name: "CoworkDaemon",
      dependencies: [
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkRegistry",
        "CoworkBackends",
        "CoworkTransport",
      ],
      swiftSettings: strict,
    ),
    // Acceptance of transport and readiness primitives.
    .testTarget(
      name: "CoworkTransportTests",
      dependencies: [
        "CoworkTransport",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),
    // Acceptance of daemon sessions and lifecycle.
    .testTarget(
      name: "CoworkDaemonTests",
      dependencies: [
        "CoworkDaemon",
        "CoworkTransport",
        "TestSupport",
      ],
      path: "Tests/CoworkDaemonTests",
      exclude: [
        "Registry",
      ],
      swiftSettings: strict,
    ),
    // Heavy registry acceptance runs in its own test process. Its load must
    // not consume the wall-clock bounds of unrelated readiness unit tests.
    // Heavy registry acceptance in an isolated test process.
    .testTarget(
      name: "CoworkRegistryWireTests",
      dependencies: [
        "CoworkDaemon",
        "CoworkTransport",
        "TestSupport",
      ],
      path: "Tests/CoworkDaemonTests/Registry",
      swiftSettings: strict,
    ),

    // Tool contracts, JSON, validation, rendering and typed cursors.
    .target(
      name: "CoworkToolKit",
      dependencies: [
        "CoworkRecords",
        "CoworkRegistry",
      ],
      swiftSettings: strict,
    ),
    // Generic JSON-RPC and MCP session machinery.
    .target(
      name: "CoworkMCP",
      dependencies: [
        "CoworkToolKit",
        "CoworkTransport",
      ],
      swiftSettings: strict,
    ),
    // Acceptance of MCP sessions and protocol plumbing.
    .testTarget(
      name: "CoworkMCPTests",
      dependencies: [
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),
    // Acceptance of result rendering, excerpts and cursors.
    .testTarget(
      name: "CoworkToolKitTests",
      dependencies: [
        "CoworkToolKit",
        "CoworkTools",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),
    // Cowork tool handlers and daemon-aware MCP composition.
    .target(
      name: "CoworkTools",
      dependencies: [
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkRecords",
        "CoworkRegistry",
      ],
      swiftSettings: strict,
    ),
    // Acceptance of cowork tool semantics and composition.
    .testTarget(
      name: "CoworkToolsTests",
      dependencies: [
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkWorkers",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),

    // Executable fixture for MCP acceptance.
    .executableTarget(
      name: "MCPProbe",
      dependencies: [
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkRecords",
      ],
      path: "Tests/TestSupport/MCPProbe",
      swiftSettings: strict,
    ),

    // Executable fixture for registry acceptance.
    .executableTarget(
      name: "RegistryProbe",
      dependencies: [
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkRecords",
      ],
      path: "Tests/RegistryProbe",
      swiftSettings: strict,
    ),

    // Shared by every suite that needs it: a seeded generator, hostile strings.
    // Shared acceptance fakes, fixtures and test utilities.
    .target(
      name: "TestSupport",
      dependencies: [
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkCLI",
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkRegistry",
        "CoworkBackends",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkTools",
      ],
      path: "Tests/TestSupport",
      exclude: [
        "MCPProbe",
      ],
      swiftSettings: strict,
    ),
  ],
)
