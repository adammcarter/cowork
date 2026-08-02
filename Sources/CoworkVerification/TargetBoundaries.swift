import Foundation

/// The dependency graph, as data a check can fail on.
///
/// A rule that lives only in `docs/architecture.md` is enforced by whoever remembers
/// to read it, which over a long build is nobody. This is that graph in a form that
/// goes red.
///
/// It is deliberately a **separate statement** of the graph rather than a parse of
/// either the markdown or `Package.swift`. Parsing one of those would make it
/// self-approving: add an edge, the check follows, and the accidental dependency is
/// ratified by the same commit that introduced it. Stated here, adding an edge means
/// saying so twice — and the drift check below catches anyone who says it once.
public enum TargetBoundaries {
    /// `target: may import`. Anything absent from a target's set is a violation, not
    /// an oversight. The absences carry as much weight as the entries:
    ///
    /// - `CoworkProcess` imports nothing. It answers in platform facts; the guardian
    ///   maps those to domain observations. Domain knowledge here is how a POSIX
    ///   module starts deciding outcomes.
    /// - `CoworkEndpointTransport` cannot reach `CoworkProcess`. A remote model must
    ///   not be one refactor away from spawning on the host.
    /// - `CoworkClient` cannot reach `CoworkStation`. The bridge owns no state and
    ///   its death cancels nothing; the missing edge is what makes that true rather
    ///   than merely documented.
    /// - `CoworkGuardian` cannot reach `CoworkLifecycleStore`. A guardian able to
    ///   name lifecycle mutation would make "owns no authority" a convention.
    public static let permitted: [String: Set<String>] = [
        "CoworkModel": [],
        "CoworkProcess": [],
        "CoworkConfiguration": ["CoworkModel"],
        "CoworkGrants": ["CoworkModel"],
        "CoworkCLITransport": ["CoworkModel", "CoworkGrants", "CoworkProcess"],
        "CoworkEndpointTransport": ["CoworkModel", "CoworkGrants"],
        "CoworkLifecycleStore": ["CoworkModel"],
        "CoworkEvidenceStore": ["CoworkModel"],
        "CoworkGuardian": ["CoworkModel", "CoworkGrants", "CoworkProcess",
                           "CoworkCLITransport", "CoworkEndpointTransport",
                           "CoworkEvidenceStore"],
        "CoworkStation": ["CoworkModel", "CoworkConfiguration", "CoworkGrants",
                          "CoworkLifecycleStore", "CoworkEvidenceStore",
                          "CoworkGuardian",
                          "CoworkCLITransport", "CoworkEndpointTransport"],
        "CoworkMCP": ["CoworkModel", "CoworkStation", "MCP"],
        "CoworkClient": ["CoworkModel", "MCP"],
        "cowork": ["CoworkMCP", "CoworkStation", "CoworkClient", "CoworkGuardian"],
        "CoworkVerification": [],
    ]

    /// Only these two may import the MCP SDK. An earlier draft of the architecture
    /// both required and forbade the client's SDK dependency; the requirement won —
    /// the stdio bridge speaks MCP — and the prohibition turned out to have been
    /// written for a target that no longer exists.
    public static let mayImportMCPSDK: Set<String> = ["CoworkMCP", "CoworkClient"]

    /// Nothing shipped may depend on the test-support target. Checked as a graph
    /// property rather than trusted, because the contamination runs both ways: the
    /// dangerous direction is not production importing it, but a production API
    /// being widened to `package` to serve it.
    public static let testSupportOnly: Set<String> = ["CoworkVerification"]

    /// What the package actually declares, read from SwiftPM rather than from source,
    /// so a dependency added in `Package.swift` cannot hide behind an import nobody
    /// has written yet.
    ///
    /// **Test targets are excluded.** They are allowed to depend on anything — that is
    /// what they are for — and the architecture's graph does not describe them. The
    /// first draft of this check omitted the filter and duly reported the boundary
    /// suite itself as both an unknown target and an illegal consumer of test support.
    /// Two red rows, neither of them about the package. Worth keeping in mind: a check
    /// that fails for its own reasons is only marginally better than one that cannot
    /// fail at all, because both teach you to stop reading it.
    public static func declared(in packageDirectory: URL) throws -> [String: Set<String>] {
        // Its own scratch path, and this is not tidiness. This runs inside
        // `swift test`, and `swift-test` holds an exclusive flock on the build
        // directory's lock for the entire run. A nested SwiftPM invocation defaulting
        // to the same `.build` blocks on a lock its own parent will not release until
        // this call returns — measured on the previous build, where it hung
        // indefinitely and took the whole suite with it. The lock file's name derives
        // from the scratch path, which is what makes the two invocations independent.
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cowork-dump-package-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", "package", "--scratch-path", scratch.path,
                             "dump-package"]
        process.currentDirectoryURL = packageDirectory
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw BoundaryError.dumpFailed(process.terminationStatus)
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let targets = root["targets"] as? [[String: Any]] else {
            throw BoundaryError.unreadablePackage
        }

        var graph: [String: Set<String>] = [:]
        for target in targets {
            guard let name = target["name"] as? String else { continue }
            if (target["type"] as? String) == "test" { continue }
            var edges: Set<String> = []
            for dependency in (target["dependencies"] as? [[String: Any]]) ?? [] {
                // `byName` is a bare string; `product` names the product first.
                if let byName = dependency["byName"] as? [Any?],
                   let value = byName.first as? String {
                    edges.insert(value)
                } else if let product = dependency["product"] as? [Any?],
                          let value = product.first as? String {
                    edges.insert(value)
                }
            }
            graph[name] = edges
        }
        return graph
    }

    /// Edges the package declares that the architecture never permitted, reported as
    /// `target → dependency` so a failure names the edge instead of making a reader
    /// diff two sets.
    public static func violations(in declared: [String: Set<String>]) -> [String] {
        declared.compactMap { target, edges -> [String]? in
            guard let allowed = permitted[target] else {
                return ["\(target) → (target is not in the architecture at all)"]
            }
            let extra = edges.subtracting(allowed)
            return extra.isEmpty ? nil : extra.sorted().map { "\(target) → \($0)" }
        }
        .flatMap { $0 }
        .sorted()
    }

    /// Targets the architecture names that the package does not declare. Distinct
    /// from a violation: a missing target means the check has not looked at anything,
    /// which must never read as having looked and found nothing.
    public static func missing(from declared: [String: Set<String>]) -> [String] {
        permitted.keys.filter { declared[$0] == nil }.sorted()
    }
}

public enum BoundaryError: Error {
    case dumpFailed(Int32)
    case unreadablePackage
}
