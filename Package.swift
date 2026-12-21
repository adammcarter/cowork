// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
]

/// cowork dispatches work to other agents and watches it.
///
/// Fifteen targets in eight boxes, listed from the bottom of the graph upward:
/// failure words, the platform, the Contract, configuration and records, the
/// engine, the daemon, the front door, and the entry that composes them.
/// A target depends only on targets listed above it, and only on the ones its
/// box may import; the gate builds with the explicit import check, so an
/// import this manifest does not declare is a build error.
///
///   Entry       may import every box
///   Front door  Contract, Platform; swift-sdk in CoworkMCP only
///   Daemon      Engine, Records, Config, Contract, Platform
///   Engine      Records, Config, Contract, Platform
///   Records     Contract, Platform
///   Config      Contract, Platform, swift-toml
///   Contract    failure words only: values, no I/O
///   Platform    failure words only
///
/// Versions are pinned exactly. A release should build the same bytes today
/// and in a year, and `from:` quietly moves under you.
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
    .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
    .package(url: "https://github.com/mattt/swift-toml.git", exact: "2.0.0"),
    .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0"),
    .package(url: "https://github.com/apple/swift-log.git", exact: "1.18.0"),
  ],
  targets: [
    // MARK: - Failures (the leaf)

    /// What a failure may say: its fixed word, the id it is about, and where
    /// its detail is written. It depends on nothing of ours, so every box may
    /// depend on it.
    .target(
      name: "CoworkFailures",
      swiftSettings: strict,
    ),

    /// Proves a word cannot be built from input, that nothing able to hold text
    /// crosses with one, and that a detail is written escaped on one line.
    .testTarget(
      name: "CoworkFailuresTests",
      dependencies: [
        "CoworkFailures",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Platform

    /// Shared file operations: atomic writes, permissions, locks, directory
    /// creation, published files.
    .target(
      name: "CoworkFiles",
      dependencies: [
        "CoworkFailures",
      ],
      swiftSettings: strict,
    ),

    /// Proves a file is written, locked, published and permitted the way the
    /// kernel is asked to, and that a committed value says nothing of itself.
    .testTarget(
      name: "CoworkFilesTests",
      dependencies: [
        "CoworkFiles",
      ],
      swiftSettings: strict,
    ),

    /// Byte channels, framing, unix sockets, readiness and process identity:
    /// the plumbing every process boundary crosses.
    .target(
      name: "CoworkTransport",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
      ],
      swiftSettings: strict,
    ),

    /// Proves bytes cross a process boundary whole and in order: framing, the
    /// socket's address and its peers, writes that take turns, and one loop
    /// that waits on the kernel for everybody.
    .testTarget(
      name: "CoworkTransportTests",
      dependencies: [
        "CoworkTransport",
        "TestSupport",
        "CoworkDaemon",
        "CoworkRecords",
        "CoworkWorkers",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Contract

    /// The one vocabulary every box speaks: ids, the request, the record, the
    /// ask and the answer, and the DaemonCalling seam the front door is
    /// handed. Values only: it imports Foundation and CoworkFailures and
    /// nothing else, and holds no actor or class.
    .target(
      name: "CoworkContract",
      dependencies: [
        "CoworkFailures",
      ],
      swiftSettings: strict,
    ),

    /// Proves the words every box shares mean the same everywhere: an id's
    /// grammar, a state's future, and a snapshot compared field by field.
    .testTarget(
      name: "CoworkContractTests",
      dependencies: [
        "CoworkContract",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Config

    /// Turns ~/.cowork/config.toml into typed rows: the schema every key is
    /// validated against, the v1 loader, credentials, and the refusals a bad
    /// file earns.
    .target(
      name: "CoworkConfig",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkContract",
        .product(name: "TOML", package: "swift-toml"),
      ],
      swiftSettings: strict,
    ),

    /// Proves the reader, the schema and every refusal path, against a corpus
    /// of real files: `valid/` loads, `invalid/` earns exactly the refusals
    /// listed beside it, `malformed/` is answered rather than crashed on.
    .testTarget(
      name: "CoworkConfigTests",
      dependencies: [
        "CoworkConfig",
        "CoworkContract",
        "CoworkWorkers",
        "TestSupport",
      ],
      resources: [
        .copy("Fixtures"),
      ],
      swiftSettings: strict,
    ),

    // MARK: - Records

    /// Keeps what must outlive every process: dispatch records, retained
    /// output, task notes, and the retention ceilings that drop them.
    .target(
      name: "CoworkRecords",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkContract",
      ],
      swiftSettings: strict,
    ),

    /// Proves a record is written whole, once, under its own lock, and reads
    /// back equal from disk and from memory alike.
    .testTarget(
      name: "CoworkRecordsTests",
      dependencies: [
        "CoworkRecords",
        "CoworkContract",
        "CoworkTransport",
        "TestSupport",
        "CoworkConfig",
        "CoworkWorkers",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Engine

    /// Runs exactly one dispatch: builds the invocation from the configured
    /// row, places credentials and tool servers, reads the worker's stream
    /// and settles its verdict.
    .target(
      name: "CoworkWorkers",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkTransport",
        "CoworkContract",
        "CoworkConfig",
        "CoworkRecords",
      ],
      swiftSettings: strict,
    ),

    /// Proves one dispatch's pieces: a process spawned exactly as specified and
    /// stopped as a group, stdin fed whole, both streams captured in order, and
    /// a row's tokens filled once and never in a key.
    .testTarget(
      name: "CoworkWorkersTests",
      dependencies: [
        "CoworkWorkers",
        "CoworkContract",
        "CoworkConfig",
        "CoworkFiles",
        "CoworkRecords",
        "TestSupport",
        "CoworkRegistry",
        "CoworkDaemon",
        "CoworkTools",
        "CoworkTransport",
      ],
      resources: [
        .copy("Fixtures"),
      ],
      swiftSettings: strict,
    ),

    /// Holds the many dispatches one cowork is responsible for, fed by the
    /// Workers settlement path: the ledger, adoption and conversations.
    .target(
      name: "CoworkRegistry",
      dependencies: [
        "CoworkFailures",
        "CoworkContract",
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
      ],
      swiftSettings: strict,
    ),

    .testTarget(
      name: "CoworkRegistryTests",
      dependencies: [
        "CoworkRegistry",
        "CoworkContract",
        "CoworkConfig",
        "CoworkFiles",
        "CoworkRecords",
        "CoworkWorkers",
        "TestSupport",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkToolKit",
        "CoworkTools",
      ],
      swiftSettings: strict,
    ),

    /// Probes and describes what each configured backend can do, reporting
    /// observed facts and never inventing a verdict.
    .target(
      name: "CoworkBackends",
      dependencies: [
        "CoworkFailures",
        "CoworkContract",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkTransport",
        "CoworkWorkers",
      ],
      swiftSettings: strict,
    ),

    /// Proves a backend row discloses only what was observed, that a listing
    /// runs bounded in the row's own homes, and that an unreachable endpoint
    /// names the stop it reached.
    .testTarget(
      name: "CoworkBackendsTests",
      dependencies: [
        "CoworkBackends",
        "CoworkContract",
        "CoworkConfig",
        "CoworkWorkers",
        "TestSupport",
        "CoworkDaemon",
        "CoworkRegistry",
        "CoworkRecords",
        "CoworkTools",
        "CoworkTransport",
        "CoworkToolKit",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Daemon

    /// The one resident per user: lifecycle, admission, configuration reload,
    /// and both ends of the socket, the served wire and the client that calls
    /// it.
    .target(
      name: "CoworkDaemon",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkTransport",
        "CoworkContract",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkRegistry",
        "CoworkBackends",
      ],
      swiftSettings: strict,
    ),

    /// Proves the daemon's lifecycle: detachment from the starting terminal,
    /// admission, configuration reread per session, and that detached work
    /// survives the death of whoever started it.
    .testTarget(
      name: "CoworkDaemonTests",
      dependencies: [
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkFiles",
        "CoworkContract",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "TestSupport",
        "CoworkFailures",
        "CoworkRegistry",
        "CoworkBackends",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Front door

    /// The vocabulary tools are written in: JSON, tool handling, results and
    /// failures, schemas, argument validation, bounded excerpts and typed
    /// cursors.
    .target(
      name: "CoworkToolKit",
      dependencies: [
        "CoworkFailures",
        "CoworkContract",
      ],
      swiftSettings: strict,
    ),

    /// Proves the vocabulary tools are written in: bounded, escaped rendering
    /// that no hostile scalar can reorder or forge, and cursors that carry
    /// their exact query.
    .testTarget(
      name: "CoworkToolKitTests",
      dependencies: [
        "CoworkContract",
        "CoworkDaemon",
        "CoworkFailures",
        "CoworkRecords",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkTransport",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),

    /// cowork's MCP session on the official Swift SDK, protocol 2026-07-28
    /// only. The only target that imports the SDK; host capabilities arrive
    /// as small protocols.
    .target(
      name: "CoworkMCP",
      dependencies: [
        "CoworkFailures",
        "CoworkTransport",
        "CoworkContract",
        "CoworkToolKit",
        .product(name: "MCP", package: "swift-sdk"),
        .product(name: "Logging", package: "swift-log"),
      ],
      swiftSettings: strict,
    ),

    /// Proves the protocol plumbing over a real stdio pair, including what
    /// happens when the harness hangs up mid-call.
    .testTarget(
      name: "CoworkMCPTests",
      dependencies: [
        "CoworkContract",
        "CoworkFailures",
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkTransport",
        "TestSupport",
        .product(name: "MCP", package: "swift-sdk"),
        "CoworkDaemon",
        "CoworkRecords",
        "CoworkRegistry",
        "CoworkWorkers",
      ],
      swiftSettings: strict,
    ),

    /// cowork's own tools and the composition that serves them: parent tools,
    /// worker tools and utility tools. It reaches the daemon only through the
    /// Contract's DaemonCalling, which Entry hands it.
    .target(
      name: "CoworkTools",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkTransport",
        "CoworkContract",
        "CoworkToolKit",
        "CoworkMCP",
      ],
      // cowork's own skills, built into the binary: each name is a link to
      // the one copy under skills/, which stays the source of truth.
      resources: [
        .embedInCode("Skills/cowork-dispatch.md"),
        .embedInCode("Skills/cowork-setup.md"),
        .embedInCode("Skills/cowork-workers.md"),
      ],
      swiftSettings: strict,
    ),

    /// Proves each tool's semantics and the rules that hold across them:
    /// approval posture, standing text that cannot forge cowork's own fields,
    /// and bounded output paging.
    .testTarget(
      name: "CoworkToolsTests",
      dependencies: [
        "CoworkContract",
        "CoworkFailures",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkTransport",
        "TestSupport",
        "CoworkDaemon",
        "CoworkRecords",
        "CoworkRegistry",
        "CoworkFiles",
        "CoworkConfig",
        "CoworkWorkers",
        "CoworkBackends",
        "CoworkMCP",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Entry

    /// The verbs, and the composition that wires each one to the daemon,
    /// engine and front-door capabilities it needs. The only target that may
    /// name every box.
    .target(
      name: "CoworkCLI",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkTransport",
        "CoworkContract",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkRegistry",
        "CoworkBackends",
        "CoworkDaemon",
        "CoworkToolKit",
        "CoworkMCP",
        "CoworkTools",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: strict,
    ),

    /// The binary itself: argument parsing and nothing else. Every verb it
    /// offers is defined in CoworkCLI.
    .executableTarget(
      name: "Cowork",
      dependencies: [
        "CoworkCLI",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: strict,
    ),

    /// Drives the binary end to end: option precedence, the install script's
    /// promises, and coexistence with a predecessor on the same PATH.
    .testTarget(
      name: "CoworkBinaryTests",
      dependencies: [
        "CoworkCLI",
        "TestSupport",
        "CoworkFailures",
        "CoworkTransport",
        "CoworkContract",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkRegistry",
        "CoworkDaemon",
        "CoworkToolKit",
        "CoworkTools",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: strict,
    ),

    // MARK: - Test fixtures

    /// A real MCP server in a separate process, so session tests can prove
    /// behaviour across a genuine process boundary rather than in-process.
    .executableTarget(
      name: "MCPProbe",
      dependencies: [
        "CoworkContract",
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkConfig",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkRecords",
        "CoworkFailures",
        "CoworkRegistry",
      ],
      path: "Tests/TestSupport/MCPProbe",
      swiftSettings: strict,
    ),

    /// Shared across every suite: the fakes that stand in for each protocol
    /// seam and the fixtures that build a subject. It gains a dependency when
    /// the first fake that needs one lands.
    .target(
      name: "TestSupport",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkTransport",
        "CoworkContract",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkWorkers",
        "CoworkToolKit",
        "CoworkMCP",
        "CoworkTools",
        "CoworkRegistry",
        "CoworkBackends",
        "CoworkDaemon",
        "CoworkCLI",
      ],
      path: "Tests/TestSupport",
      exclude: [
        "MCPProbe",
      ],
      swiftSettings: strict,
    ),
  ],
)
