// swift-tools-version: 6.0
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
// The edges below are the whole point, and each absence is deliberate:
//
//   CoworkProcess imports nothing          it answers in platform facts, not domain
//                                          outcomes. The guardian does that mapping.
//   CoworkEndpointTransport lacks Process  a remote model must not be one refactor
//                                          away from spawning anything. One transport
//                                          target could not express that.
//   CoworkClient lacks Station             the bridge holds no authority and its
//                                          death cancels nothing; it must not be able
//                                          to reach in and pretend otherwise.
//   CoworkGuardian lacks LifecycleStore    a guardian must be unable to name lifecycle
//                                          mutation at all. It observes; the station
//                                          decides.
//
// See docs/architecture.md for the argument behind each.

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
        // The narrow cross-target vocabulary. Depends on nothing, and stays narrow on
        // purpose: the old build grew four different Outcome types for one idea, and a
        // model module that accepts everything becomes Common under a better name. A
        // symbol enters only when its meaning is stable across at least two module
        // boundaries and no owning module can expose something narrower.
        .target(name: "CoworkModel"),

        // Every Darwin process, descriptor, process-group, signal, liveness and
        // containment operation, with exactly one owner.
        //
        // This is the most strongly evidenced boundary in the package. The old build
        // had three separate posix_spawn sites that had drifted apart, and all three
        // of its worst defects lived in that drift: a child inheriting a sibling's
        // death pipe and orphaning its keeper; a death-pipe writer without FD_CLOEXEC
        // that any foreign spawn could hold open forever; and no signal mask anywhere,
        // so every worker was born unable to hear SIGTERM and every "graceful"
        // termination was really the SIGKILL.
        //
        // It imports no cowork target, deliberately.
        .target(name: "CoworkProcess"),

        // Untrusted parsing, kept side-effect-free and unable to reach authority.
        .target(name: "CoworkConfiguration", dependencies: ["CoworkModel"]),

        // Authority materialisation: credentials, child environment, workspace
        // handles, standing files, teardown permits. It may consume a validated
        // request; it must never parse configuration or decide lifecycle. The split
        // from Configuration is a trust boundary, not a preference.
        .target(name: "CoworkGrants", dependencies: ["CoworkModel"]),

        // Speaks a CLI agent's protocol. Legitimately holds process authority.
        .target(name: "CoworkCLITransport",
                dependencies: ["CoworkModel", "CoworkGrants", "CoworkProcess"]),

        // Speaks an HTTP endpoint's dialect. Must compile without CoworkProcess.
        .target(name: "CoworkEndpointTransport",
                dependencies: ["CoworkModel", "CoworkGrants"]),

        // One crash-consistency protocol with one owner: the record, the reducer,
        // terminal-claim rules, generations, and the history that publishes them.
        //
        // These were two targets in the rejected design. Splitting them let the
        // compiler permit a state commit without its event — legal half-operations of
        // one transaction, which is precisely the failure this rewrite exists to
        // remove: state decided in one place, published in another.
        .target(name: "CoworkLifecycleStore", dependencies: ["CoworkModel"]),

        // Bounded per-dispatch worker output. Separate from lifecycle because a
        // guardian must be able to write evidence while remaining unable to name
        // lifecycle mutation. Different writers, authority, volume and retention.
        .target(name: "CoworkEvidenceStore", dependencies: ["CoworkModel"]),

        // One dispatch, one process. Owns execution, clocks, containment and
        // observation; owns no authority. Maps CoworkProcess's platform facts into
        // domain observations.
        .target(name: "CoworkGuardian",
                dependencies: ["CoworkModel", "CoworkGrants", "CoworkProcess",
                               "CoworkCLITransport", "CoworkEndpointTransport",
                               "CoworkEvidenceStore"]),

        // The resident service and composition root: the only lifecycle authority.
        // High fan-out is acceptable here and nowhere else — composing is its job. It
        // also absorbed dispatch-plan assembly and authoritative query semantics,
        // which were separate targets in the rejected design and had no independent
        // authority to justify themselves.
        .target(name: "CoworkStation",
                dependencies: ["CoworkModel", "CoworkConfiguration", "CoworkGrants",
                               "CoworkLifecycleStore", "CoworkEvidenceStore",
                               "CoworkGuardian",
                               "CoworkCLITransport", "CoworkEndpointTransport"]),

        // Inbound: authenticated loopback MCP into the station.
        .target(name: "CoworkMCP",
                dependencies: ["CoworkModel", "CoworkStation",
                               .product(name: "MCP", package: "swift-sdk")]),

        // Outbound: reach the station, bridge stdio, check compatibility, front the
        // reader commands, carry __declare. Owns no state. Must not import
        // CoworkStation — that absence is the boundary.
        .target(name: "CoworkClient",
                dependencies: ["CoworkModel",
                               .product(name: "MCP", package: "swift-sdk")]),

        // Routing only. A source check rejects business logic here, because this is
        // the one target importing both authority and non-authority modules, and it
        // could otherwise bypass every seam in the package.
        .executableTarget(name: "cowork",
                          dependencies: ["CoworkMCP", "CoworkStation",
                                         "CoworkClient", "CoworkGuardian"]),

        // Test support, never linked into production. Black-box acceptance against the
        // built executable, plus immutable fixtures — deliberately NOT a container
        // with reach into every module. Package-level access is package-wide, so a
        // test-support target that needs internals tempts someone to widen a
        // production API to serve it. Per-module white-box tests belong in real test
        // targets using @testable, not here.
        .target(name: "CoworkVerification"),

        .testTarget(name: "BoundaryTests", dependencies: ["CoworkVerification"]),
    ]
)
