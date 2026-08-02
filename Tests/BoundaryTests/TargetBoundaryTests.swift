import Foundation
import Testing

import Verification

/// The architecture, checked against the package rather than trusted.
///
/// Milestone one delivers no behaviour, so these are the whole of its evidence: the
/// twelve targets exist, and the edges between them are the ones that were argued
/// for. Everything built later grows inside this shape.
@Suite("the declared package matches the architecture")
struct TargetBoundaryTests {
    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // BoundaryTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
    }

    @Test("every target the architecture names is declared")
    func everyTargetExists() throws {
        let declared = try TargetBoundaries.declared(in: packageRoot)
        let missing = TargetBoundaries.missing(from: declared)
        #expect(missing.isEmpty,
                """
                the architecture names targets the package does not declare: \(missing).
                A missing target is not a passing check — nothing was looked at.
                """)
    }

    @Test("no target imports something the architecture did not permit")
    func noUnpermittedEdge() throws {
        let declared = try TargetBoundaries.declared(in: packageRoot)
        let violations = TargetBoundaries.violations(in: declared)
        #expect(violations.isEmpty,
                """
                edges the architecture never permitted: \(violations).
                Each absence in the permitted graph is an argument — see the doc
                comment on TargetBoundaries.permitted before widening one.
                """)
    }

    /// Called out separately from the general edge check because these four absences
    /// are the ones a hurried change is most likely to erase, and because a failure
    /// here should say *which* guarantee just died rather than only naming an edge.
    @Test("the load-bearing absences hold", arguments: [
        ("Platform", "Contracts",
         "Platform answers in platform facts. Domain knowledge here is how a POSIX module starts deciding outcomes."),
        ("EndpointTransport", "Platform",
         "a remote model must not be one refactor away from spawning on this host."),
        ("Client", "Station",
         "the bridge owns no state and its death cancels nothing; this missing edge is what makes that true."),
        ("Guardian", "LifecycleStore",
         "a guardian able to name lifecycle mutation would hold cross-dispatch authority, which is the station's alone."),
        ("Station", "CLITransport",
         "SwiftPM cannot grant the station probes-only access to a module the guardian executes through; a probe that starts a process would run outside containment."),
        ("Station", "EndpointTransport",
         "same reason as CLITransport: any API the guardian can name here, the station could name too."),
    ])
    func loadBearingAbsencesHold(target: String, forbidden: String, because: String) throws {
        let declared = try TargetBoundaries.declared(in: packageRoot)
        let edges = try #require(declared[target], "\(target) is not declared at all")
        #expect(!edges.contains(forbidden),
                "\(target) must not import \(forbidden): \(because)")
    }

    @Test("only the two protocol-edge targets import the MCP SDK")
    func sdkImportersAreExactlyTwo() throws {
        let declared = try TargetBoundaries.declared(in: packageRoot)
        let importers = Set(declared.filter { $0.value.contains("MCP") }.keys)
        #expect(importers == TargetBoundaries.mayImportMCPSDK,
                """
                the SDK must enter through exactly \(TargetBoundaries.mayImportMCPSDK.sorted()); \
                found \(importers.sorted()).
                """)
    }

    @Test("nothing shipped depends on the test-support target")
    func productionNeverDependsOnVerification() throws {
        let declared = try TargetBoundaries.declared(in: packageRoot)
        let dependants = declared
            .filter { !TargetBoundaries.testSupportOnly.contains($0.key) }
            .filter { !$0.value.isDisjoint(with: TargetBoundaries.testSupportOnly) }
            .keys.sorted()
        #expect(dependants.isEmpty,
                """
                these depend on test support: \(dependants). Note this is the easy half — \
                the dangerous direction is a production API widened to `package` to serve \
                the test target, which this check cannot see.
                """)
    }

    @Test("the package publishes only the executable")
    func onlyTheExecutableIsAProduct() throws {
        let text = try String(contentsOf: packageRoot.appendingPathComponent("Package.swift"),
                              encoding: .utf8)
        #expect(!text.contains(".library("),
                """
                a library product would make the internal targets externally importable, \
                and merging two of them would then be a source-breaking change for \
                dependants. Exposing one is a deliberate decision about this package's \
                public surface, not a convenience.
                """)
    }
}
