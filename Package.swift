// swift-tools-version: 6.2
import PackageDescription

// Twelve libraries, one executable, one test-support target.
//
// **Only the executable is a product.** The libraries are internal compiler
// boundaries, not an API for anyone else — which is why merging two of them later
// is not a source-breaking change for anything depending on cowork. That matters:
// an earlier draft argued for fewer targets partly on the grounds that merging
// would break dependants, and that argument only holds if the libraries are
// exposed. They are not, and this file is where that stays true.
//
// **Twelve, not sixteen.** An adversarial review cut four proposed targets. The bar
// it set, and the bar any future proposal must clear: a target earns its existence
// only by enforcing a forbidden dependency, isolating a materially different
// authority set, separating a process or protocol boundary, or giving one measured
// drift-prone concept exactly one owner. "It has a distinct reason to change" is not
// enough — files and types have distinct reasons to change.
//
// **Two names keep a qualifier because Swift forces it.** `Platform` is the process
// module: naming it `Process` would collide with `Foundation.Process`, and a module
// that shadows the type it exists to replace is a trap. `MCPServer` is the inbound
// adapter: `MCP` is the SDK's own module name. Everything else is unprefixed —
// module names are already namespaced by the package, so the old `CoworkStation`
// only ever stuttered at its own call sites.
//
// **Directories group targets by the abstraction they share**, and the grouping is
// an argument rather than filing. `Trust/` holds Configuration and Grants because
// the split between them is a trust boundary, not a layering preference: a parser
// must not acquire credential bytes, and authority code must not read raw config.
//
// The edges below are the whole point, and each absence is deliberate:
//
//   Platform imports nothing            it answers in platform facts, not domain
//                                       outcomes. The guardian does that mapping.
//   EndpointTransport lacks Platform    a remote model must not be one refactor away
//                                       from spawning anything. One transport target
//                                       could not express that.
//   Client lacks Station                the bridge holds no authority and its death
//                                       cancels nothing; it must not be able to reach
//                                       in and pretend otherwise.
//   Guardian lacks LifecycleStore       a guardian must be unable to name lifecycle
//                                       mutation at all. It observes; the station
//                                       decides.
//   Station lacks both transports       it asks the guardian to probe and returns
//                                       typed facts. An earlier draft let Station
//                                       import them "for capability probes only" —
//                                       prose SwiftPM cannot enforce. Any execution
//                                       API the guardian can name, the station could
//                                       name too, and a probe that starts a process
//                                       would then run outside containment entirely.
//
// See docs/architecture.md for the argument behind each.

// **Every target is built with warnings as errors**, which is why `strict` below is
// attached to all sixteen rather than to the ones somebody remembered. A warning
// nobody must act on is a warning everybody scrolls past, and the next real one hides
// in that noise — this build already carried one, a `[RawPipe]` captured into a
// concurrent closure, sitting unread among the routine output. The tools version is
// 6.2 for `treatAllWarnings`, which is where SwiftPM first offers it; the alternative
// was `unsafeFlags`, and a flag that bars this package from ever being a dependency
// is too high a price for a setting SwiftPM names properly.
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "cowork",
    platforms: [.macOS(.v14)],
    products: [
        // One product. Adding a library product here is a decision about this
        // package's public surface, not a convenience — see the note above.
        .executable(name: "cowork", targets: ["cowork"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git",
                 .upToNextMinor(from: "0.12.1")),
    ],
    targets: [
        // ── Vocabulary ──────────────────────────────────────────────────────────
        // The narrow cross-target contract vocabulary. Depends on nothing, and stays
        // narrow on purpose: the old build grew four different Outcome types for one
        // idea, and a model module that accepts everything becomes Common under a
        // better name. A symbol enters only when its meaning is stable across at
        // least two module boundaries and no owning module can expose something
        // narrower.
        .target(name: "Contracts", path: "Sources/Vocabulary/Contracts",
                swiftSettings: strict),

        // ── System ──────────────────────────────────────────────────────────────
        // Every Darwin process, descriptor, process-group, signal, liveness and
        // containment operation, with exactly one owner.
        //
        // The most strongly evidenced boundary in the package. The old build had
        // three separate posix_spawn sites that had drifted apart, and all three of
        // its worst defects lived in that drift: a child inheriting a sibling's death
        // pipe and orphaning its keeper; a death-pipe writer without FD_CLOEXEC that
        // any foreign spawn could hold open forever; and no signal mask anywhere, so
        // every worker was born unable to hear SIGTERM and every "graceful"
        // termination was really the SIGKILL.
        //
        // It imports no cowork target, deliberately.
        .target(name: "Platform", path: "Sources/System/Platform",
                swiftSettings: strict),

        // ── Trust ───────────────────────────────────────────────────────────────
        // Untrusted parsing, kept side-effect-free and unable to reach authority.
        .target(name: "Configuration", dependencies: ["Contracts"],
                path: "Sources/Trust/Configuration",
                swiftSettings: strict),

        // Authority materialisation: credentials, child environment, workspace
        // handles, standing files, teardown permits. It may consume a validated
        // request; it must never parse configuration or decide lifecycle.
        .target(name: "Grants", dependencies: ["Contracts"],
                path: "Sources/Trust/Grants",
                swiftSettings: strict),

        // ── Transports ──────────────────────────────────────────────────────────
        // Speaks a CLI agent's protocol. Legitimately holds process authority.
        .target(name: "CLITransport",
                dependencies: ["Contracts", "Grants", "Platform"],
                path: "Sources/Transports/CLITransport",
                swiftSettings: strict),

        // Speaks an HTTP endpoint's dialect. Must compile without Platform.
        .target(name: "EndpointTransport",
                dependencies: ["Contracts", "Grants"],
                path: "Sources/Transports/EndpointTransport",
                swiftSettings: strict),

        // ── Persistence ─────────────────────────────────────────────────────────
        // One crash-consistency protocol with one owner: the record, the reducer,
        // terminal-claim rules, generations, and the history that publishes them.
        //
        // These were two targets in the rejected design. Splitting them let the
        // compiler permit a state commit without its event — legal half-operations
        // of one transaction, which is precisely the failure this rewrite exists to
        // remove: state decided in one place, published in another.
        .target(name: "LifecycleStore", dependencies: ["Contracts"],
                path: "Sources/Persistence/LifecycleStore",
                swiftSettings: strict),

        // Bounded per-dispatch worker output. Separate from lifecycle because a
        // guardian must be able to write evidence while remaining unable to name
        // lifecycle mutation. Different writers, authority, volume and retention.
        .target(name: "EvidenceStore", dependencies: ["Contracts"],
                path: "Sources/Persistence/EvidenceStore",
                swiftSettings: strict),

        // ── Runtime ─────────────────────────────────────────────────────────────
        // One dispatch, one process. It holds only station-issued, dispatch-bound
        // execution capability: its own worker's process group, scoped grant
        // handles, and append-only evidence and journal rights. It cannot derive
        // broader grants, mutate lifecycle, query another dispatch, issue teardown
        // permits, or act after revocation.
        //
        // An earlier draft said "owns no authority", which was simply false — a
        // guardian that spawns, signals and writes evidence plainly holds some. The
        // real distinction is per-dispatch execution authority versus lifecycle and
        // cross-dispatch authority, and only the second belongs to the station.
        // Left vague, two people build different capability models and both claim
        // to have followed this.
        .target(name: "Guardian",
                dependencies: ["Contracts", "Grants", "Platform",
                               "CLITransport", "EndpointTransport", "EvidenceStore"],
                path: "Sources/Runtime/Guardian",
                swiftSettings: strict),

        // The resident service and composition root: the only lifecycle authority.
        // High fan-out is acceptable here and nowhere else — composing is its job.
        // It cannot import either transport: it asks the guardian to probe and
        // receives typed facts back. Plan assembly and query semantics stayed here;
        // direct transport invocation is what it had to shed.
        //
        // It also absorbed dispatch-plan assembly and authoritative query semantics,
        // which were separate targets in the rejected design and had no independent
        // authority to justify themselves.
        .target(name: "Station",
                dependencies: ["Contracts", "Configuration", "Grants",
                               "LifecycleStore", "EvidenceStore", "Guardian"],
                path: "Sources/Runtime/Station",
                swiftSettings: strict),

        // ── Protocol edges ──────────────────────────────────────────────────────
        // Inbound: authenticated loopback MCP into the station.
        .target(name: "MCPServer",
                dependencies: ["Contracts", "Station",
                               .product(name: "MCP", package: "swift-sdk")],
                path: "Sources/Protocol/MCPServer",
                swiftSettings: strict),

        // Outbound: reach the station, bridge stdio, check compatibility, front the
        // reader commands, carry __declare. Owns no state. Must not import Station —
        // that absence is the boundary.
        .target(name: "Client",
                dependencies: ["Contracts",
                               .product(name: "MCP", package: "swift-sdk")],
                path: "Sources/Protocol/Client",
                swiftSettings: strict),

        // ── Executable ──────────────────────────────────────────────────────────
        // Routing only. A source check rejects business logic here, because this is
        // the one target importing both authority and non-authority modules, and it
        // could otherwise bypass every seam in the package.
        .executableTarget(name: "cowork",
                          dependencies: ["MCPServer", "Station", "Client", "Guardian"],
                          path: "Sources/cowork",
                          swiftSettings: strict),

        // ── Test support ────────────────────────────────────────────────────────
        // Never linked into production. Black-box acceptance against the built
        // executable, plus immutable fixtures — deliberately NOT a container with
        // reach into every module. Package-level access is package-wide, so a
        // test-support target that needs internals tempts someone to widen a
        // production API to serve it. Per-module white-box tests belong in real test
        // targets using @testable, not here. It sits outside the layer directories
        // because it is not a layer.
        .target(name: "Verification", path: "Sources/Verification",
                swiftSettings: strict),

        .testTarget(name: "BoundaryTests", dependencies: ["Verification"],
                    swiftSettings: strict),

        // White-box tests for the one module whose defects are all invisible from
        // outside a child process. They compile their own C fixture and read the
        // descriptor table, signal mask, argv and environment a child was actually
        // born with — which is the only vantage point from which the three drift
        // defects above are observable at all.
        .testTarget(name: "PlatformTests", dependencies: ["Platform"],
                    swiftSettings: strict),
    ]
)
