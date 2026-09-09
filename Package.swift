// swift-tools-version: 6.2
import PackageDescription

/// A warning is an error, in every target, from the first line. A warning that
/// is allowed to stand teaches everyone to stop reading them, and then the one
/// that mattered is lost in the noise.
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

/// The package is filled one feature at a time. The `Cowork` target exists so
/// there is something for Xcode to open and for the first red test to import; it
/// is replaced, not extended, when the first feature lands.
let package = Package(
  name: "cowork",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "cowork", targets: ["Cowork"])],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.0"),
    // The one TOML reader, behind DocumentReading; nothing else imports it.
    .package(url: "https://github.com/mattt/swift-toml.git", from: "2.0.0"),
  ],
  targets: [
    .executableTarget(
      name: "Cowork",
      dependencies: [
        "CoworkCLI",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: strict,
    ),
    .target(
      name: "CoworkCLI",
      dependencies: [
        "CoworkTools",
        "CoworkWire",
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
    .testTarget(
      name: "CoworkBinaryTests",
      dependencies: ["CoworkCLI", "TestSupport"],
      exclude: ["journey.py"],
      swiftSettings: strict,
    ),

    .target(name: "CoworkFiles", path: "Sources/Engine/CoworkFiles", swiftSettings: strict),

    // The engine. Config is first because everything above it reads it.
    .target(
      name: "CoworkConfig",
      dependencies: ["CoworkFiles", .product(name: "TOML", package: "swift-toml")],
      path: "Sources/Engine/CoworkConfig",
      swiftSettings: strict,
    ),
    .testTarget(
      name: "CoworkConfigTests",
      dependencies: ["CoworkConfig", "CoworkWorkers", "TestSupport"],
      path: "Tests/Engine/CoworkConfigTests",
      // Real files, one case each: valid/, malformed/, invalid/ with the
      // refusal paths each earns beside it.
      resources: [.copy("Fixtures")],
      swiftSettings: strict,
    ),

    .target(
      name: "CoworkRecords",
      dependencies: ["CoworkFiles"],
      path: "Sources/Engine/CoworkRecords",
      swiftSettings: strict,
    ),
    .testTarget(
      name: "CoworkRecordsTests",
      dependencies: ["CoworkRecords", "TestSupport"],
      path: "Tests/Engine/CoworkRecordsTests",
      swiftSettings: strict,
    ),

    .target(
      name: "CoworkWorkers",
      dependencies: [
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkReadiness",
      ],
      path: "Sources/Engine/CoworkWorkers",
      swiftSettings: strict,
    ),
    .testTarget(
      name: "CoworkWorkersTests",
      dependencies: ["CoworkWorkers", "TestSupport"],
      path: "Tests/Engine/CoworkWorkersTests",
      swiftSettings: strict,
    ),

    .target(
      name: "CoworkBackends",
      dependencies: ["CoworkConfig", "CoworkWorkers"],
      path: "Sources/Engine/CoworkBackends",
      swiftSettings: strict,
    ),
    .testTarget(
      name: "CoworkBackendsTests",
      dependencies: ["CoworkBackends", "TestSupport"],
      path: "Tests/Engine/CoworkBackendsTests",
      swiftSettings: strict,
    ),

    // What one cowork holds about the dispatches it is responsible for. Waiting
    // is the first piece: a suspension fed by the settlement path in Workers.
    .target(
      name: "CoworkRegistry",
      dependencies: ["CoworkRecords", "CoworkWorkers"],
      path: "Sources/Engine/CoworkRegistry",
      swiftSettings: strict,
    ),
    .testTarget(
      name: "CoworkRegistryTests",
      dependencies: ["CoworkRegistry", "CoworkRecords", "CoworkWorkers", "TestSupport"],
      path: "Tests/Engine/CoworkRegistryTests",
      swiftSettings: strict,
    ),

    .target(name: "CoworkReadiness", path: "Sources/CoworkWire/Readiness", swiftSettings: strict),

    // Transport: the daemon, the socket it accepts on, and who is on the other end.
    .target(
      name: "CoworkWire",
      dependencies: [
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkRegistry",
        "CoworkBackends",
        "CoworkReadiness",
      ],
      path: "Sources/CoworkWire",
      exclude: [
        "Readiness",
      ],
      swiftSettings: strict,
    ),
    .testTarget(
      name: "CoworkWireTests",
      dependencies: ["CoworkWire", "TestSupport"],
      path: "Tests/CoworkWireTests",
      exclude: ["Registry"],
      swiftSettings: strict,
    ),
    // Heavy registry acceptance runs in its own test process. Its load must
    // not consume the wall-clock bounds of unrelated readiness unit tests.
    .testTarget(
      name: "CoworkRegistryWireTests",
      dependencies: ["CoworkWire", "TestSupport"],
      path: "Tests/CoworkWireTests/Registry",
      swiftSettings: strict,
    ),

    .target(
      name: "CoworkTools",
      dependencies: ["CoworkWire", "CoworkRecords", "CoworkRegistry"],
      swiftSettings: strict,
    ),
    .testTarget(
      name: "CoworkToolsTests",
      dependencies: ["CoworkTools", "CoworkWorkers", "TestSupport"],
      swiftSettings: strict,
    ),

    .executableTarget(
      name: "MCPProbe",
      dependencies: ["CoworkTools", "CoworkWire", "CoworkRecords"],
      path: "Tests/TestSupport/MCPProbe",
      swiftSettings: strict,
    ),

    .executableTarget(
      name: "RegistryProbe",
      dependencies: ["CoworkWire", "CoworkRecords"],
      path: "Tests/RegistryProbe",
      swiftSettings: strict,
    ),

    // Shared by every suite that needs it: a seeded generator, hostile strings.
    .target(
      name: "TestSupport",
      dependencies: [
        "CoworkCLI",
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkRegistry",
        "CoworkBackends",
        "CoworkWire",
        "CoworkTools",
      ],
      path: "Tests/TestSupport",
      exclude: ["MCPProbe"],
      swiftSettings: strict,
    ),
  ],
)
