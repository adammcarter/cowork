// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
]

/// cowork dispatches work to other agents and watches it.
///
/// The modules below are listed from the bottom of the dependency graph
/// upward: files, then configuration and records, then the engine that runs a
/// dispatch, then the tool and protocol surfaces, and finally the CLI that
/// composes them. Nothing here depends on anything listed above it.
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
    // MARK: - Entry point

    /// The binary itself: argument parsing and nothing else. Every verb it
    /// offers is defined in CoworkCLI, so this target stays a few lines long.
    .executableTarget(
      name: "Cowork",
      dependencies: [
        "CoworkCLI",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: strict,
    ),

    /// The command verbs — stdio, serve, worker, history and daemon —
    /// and the composition that wires each one to the daemon, engine
    /// and tool capabilities it needs. The only target that may name them all.
    .target(
      name: "CoworkCLI",
      dependencies: [
        "CoworkFailures",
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

    /// Drives the installed binary end to end: option precedence, the install
    /// script's promises, and coexistence with a predecessor on the same PATH.
    .testTarget(
      name: "CoworkBinaryTests",
      dependencies: [
        "CoworkCLI",
        "TestSupport",
      ],
      exclude: [
        "Journeys/journey.py",
        "Journeys/versions.py",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Foundations

    /// What a failure may say: its fixed word, the id it is about, and where
    /// its detail is written. The bottom of the graph: it depends on nothing of
    /// ours, so everything else may depend on it.
    .target(name: "CoworkFailures", path: "Sources/CoworkFailures", swiftSettings: strict),

    /// Proves a word cannot be built from input, that nothing able to hold text
    /// crosses with one, and that a detail is written escaped on one line.
    .testTarget(
      name: "CoworkFailuresTests",
      dependencies: [
        "CoworkFailures",
      ],
      path: "Tests/CoworkFailuresTests",
      swiftSettings: strict,
    ),

    /// Shared file operations — atomic writes, permissions, directory creation.
    /// The second floor: it depends only on CoworkFailures.
    .target(
      name: "CoworkFiles",
      dependencies: [
        "CoworkFailures",
      ],
      path: "Sources/CoworkFiles",
      swiftSettings: strict,
    ),

    /// Proves the account boundary every other target inherits: what a lock
    /// file must be before it is held, that a published file appears whole,
    /// that a commitment compares without disclosing, and that a refusal names
    /// the rule and never the contents.
    .testTarget(
      name: "CoworkFilesTests",
      dependencies: [
        "CoworkFiles",
      ],
      path: "Tests/CoworkFilesTests",
      swiftSettings: strict,
    ),

    /// Typed configuration and versioned loading: the schema every key in
    /// `~/.cowork/config.toml` is validated against, the v1 loader, and the
    /// refusals a bad file earns. Config sits low because everything above it
    /// reads what the user declared.
    .target(
      name: "CoworkConfig",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        .product(name: "TOML", package: "swift-toml"),
      ],
      path: "Sources/CoworkConfig",
      swiftSettings: strict,
    ),

    /// Proves the schema, the loader and every refusal path, against a corpus
    /// of real files: `valid/` loads, `invalid/` earns exactly the refusals
    /// listed beside it, `malformed/` is answered rather than crashed on.
    .testTarget(
      name: "CoworkConfigTests",
      dependencies: [
        "CoworkConfig",
        "CoworkWorkers",
        "TestSupport",
      ],
      path: "Tests/CoworkConfigTests",
      resources: [
        .copy("Fixtures"),
      ],
      swiftSettings: strict,
    ),

    /// Durable dispatch records and retained output: what survives the process
    /// that made it, how it is ordered, and what the retention ceilings drop.
    .target(
      name: "CoworkRecords",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
      ],
      path: "Sources/CoworkRecords",
      swiftSettings: strict,
    ),

    /// Proves records survive, stay ordered newest-first, and honour their
    /// byte and age ceilings.
    .testTarget(
      name: "CoworkRecordsTests",
      dependencies: [
        "CoworkRecords",
        "TestSupport",
      ],
      path: "Tests/CoworkRecordsTests",
      swiftSettings: strict,
    ),

    /// Byte channels, framing, unix sockets, readiness and process identity.
    /// The plumbing every process boundary in cowork crosses.
    .target(
      name: "CoworkTransport",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
      ],
      swiftSettings: strict,
    ),

    /// Proves framing, socket addressing and readiness against real
    /// descriptors rather than fakes.
    .testTarget(
      name: "CoworkTransportTests",
      dependencies: [
        "CoworkTransport",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Engine

    /// Launches, watches and settles exactly one dispatch: builds the
    /// invocation from the configured row, places credentials and tool
    /// servers, reads the worker's stream and decides its verdict.
    .target(
      name: "CoworkWorkers",
      dependencies: [
        "CoworkFailures",
        "CoworkFiles",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkTransport",
      ],
      path: "Sources/CoworkWorkers",
      swiftSettings: strict,
    ),

    /// Proves invocation, credential placement, standing text, tool-server
    /// handover and settlement, including how every kind of process ending is
    /// judged.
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

    /// Probes and describes what each configured backend can actually do —
    /// reachability, model catalogues, declared approval posture — reporting
    /// observed facts and never inventing a verdict.
    .target(
      name: "CoworkBackends",
      dependencies: [
        "CoworkFailures",
        "CoworkConfig",
        "CoworkWorkers",
      ],
      path: "Sources/CoworkBackends",
      swiftSettings: strict,
    ),

    /// Proves a backend row discloses only what was observed, and that an
    /// unreachable endpoint names the stop it reached.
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

    /// Holds the many dispatches one cowork is responsible for, and observes
    /// their settlement. Waiting is a suspension fed by the settlement path in
    /// CoworkWorkers, so a caller learns of an ending without polling.
    .target(
      name: "CoworkRegistry",
      dependencies: [
        "CoworkFailures",
        "CoworkRecords",
        "CoworkWorkers",
      ],
      path: "Sources/CoworkRegistry",
      swiftSettings: strict,
    ),

    /// Proves listing, filtering, cursors and conversation continuation across
    /// many dispatches.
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

    /// The resident station: configuration reload, session attachment and
    /// admission, the dispatch service every client talks to, and orderly
    /// shutdown. Owns the socket, the lock and the pid file.
    .target(
      name: "CoworkDaemon",
      dependencies: [
        "CoworkFailures",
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

    /// Proves the daemon's lifecycle: detachment from the starting terminal,
    /// admission, configuration reread per session, and that detached work
    /// survives the death of whoever started it.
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

    /// The heavy registry acceptance suites, in a process of their own: their
    /// load would otherwise consume the wall-clock bounds that unrelated
    /// readiness tests assert against.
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

    // MARK: - Tool surfaces

    /// The vocabulary tools are written in: JSON, tool handling, results and
    /// failures, schemas, argument validation, bounded excerpts and typed
    /// cursors. Knows records and registry; knows nothing of the daemon.
    .target(
      name: "CoworkToolKit",
      dependencies: [
        "CoworkFailures",
        "CoworkRecords",
        "CoworkRegistry",
      ],
      swiftSettings: strict,
    ),

    /// Proves rendering, excerpt bounds and cursor round-trips.
    .testTarget(
      name: "CoworkToolKitTests",
      dependencies: [
        "CoworkFailures",
        "CoworkToolKit",
        "CoworkTools",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),

    /// cowork's MCP session on the official SDK, protocol 2026-07-28 only:
    /// framing and request admission in front of the SDK over CoworkTransport's
    /// byte channels, tools, tasks, cancellation, progress, transcript resources
    /// and diagnostics on stderr. Host capabilities arrive as small protocols, so
    /// this target imports neither CoworkDaemon nor CoworkRecords.
    .target(
      name: "CoworkMCP",
      dependencies: [
        "CoworkFailures",
        "CoworkToolKit",
        "CoworkTransport",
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
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "TestSupport",
        .product(name: "MCP", package: "swift-sdk"),
      ],
      swiftSettings: strict,
    ),

    /// cowork's own tools and the composition that serves them: the client
    /// that talks to the daemon, the parent tools that act on a worker, the
    /// child tools a worker calls back with, and the registry that assembles
    /// them into an MCP server.
    .target(
      name: "CoworkTools",
      dependencies: [
        "CoworkFailures",
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkRecords",
        "CoworkRegistry",
      ],
      swiftSettings: strict,
    ),

    /// Proves each tool's semantics and the rules that hold across them:
    /// approval posture, standing text that cannot forge cowork's own fields,
    /// and bounded output paging.
    .testTarget(
      name: "CoworkToolsTests",
      dependencies: [
        "CoworkFailures",
        "CoworkConfig",
        "CoworkRecords",
        "CoworkRegistry",
        "CoworkBackends",
        "CoworkDaemon",
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkWorkers",
        "TestSupport",
      ],
      swiftSettings: strict,
    ),

    // MARK: - Test fixtures

    /// A real MCP server in a separate process, so session tests can prove
    /// behaviour across a genuine process boundary rather than in-process.
    .executableTarget(
      name: "MCPProbe",
      dependencies: [
        "CoworkMCP",
        "CoworkToolKit",
        "CoworkTools",
        "CoworkConfig",
        "CoworkDaemon",
        "CoworkTransport",
        "CoworkRecords",
      ],
      path: "Tests/TestSupport/MCPProbe",
      swiftSettings: strict,
    ),

    /// A real session process for registry tests: a reader has to observe
    /// durable completion written by someone other than itself.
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

    /// Shared across every suite: the fakes that stand in for each protocol
    /// seam, the stages and rigs that assemble a subject, a seeded generator
    /// and the hostile strings the property tests draw from.
    .target(
      name: "TestSupport",
      dependencies: [
        "CoworkFailures",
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
