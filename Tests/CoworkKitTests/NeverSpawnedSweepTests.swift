@testable import CoworkKit
import Foundation
import Testing

/// The records-driven startup pass (risk R3): a crash between provisioning and
/// the spawn strands the directory at the ROOT — where the shipped condemnation
/// sweep never looks, because no durable record authorizes it to. This pass
/// closes that leak through the existing public `rollback()`, and only where a
/// dispatch record PROVES the worker was never spawned. A directory the
/// records cannot vouch for is nobody's to guess about.
///
/// The reclaim protocol itself is not touched and not re-tested here — the
/// pass decides WHICH directories reach `rollback()`, and rollback already
/// carries the quarantine discipline.
@Suite
struct NeverSpawnedSweepTests {
    private static let deletionCanary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    private let stage: URL
    private let rootURL: URL
    private let root: WorkspaceRoot
    private let store: FileSystemDispatchRecords

    init() throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("never-spawned-\(UUID().uuidString)")
        rootURL = stage.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        root = try WorkspaceRoot(at: rootURL)
        store = try FileSystemDispatchRecords(
            root: stage.appendingPathComponent("records", isDirectory: true))
    }

    private func runner() -> TeardownRunner {
        TeardownRunner(control: RealProcessControl(), root: root)
    }

    /// What a runner said about a fault with no record to land on, collected
    /// rather than left to stderr — the reporting is the behaviour under test,
    /// so it has to be readable.
    private final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        var spoken: [String] { lock.withLock { lines } }
        func note(_ line: String) { lock.withLock { lines.append(line) } }
    }

    @Test func `a records root the pass cannot read is reported, not passed over silently`()
        throws {
        // One store error skipped the ENTIRE pass — every stranded directory
        // left where it is, and not a word said. The directories staying is
        // the right direction; the silence is not (ADR 001 clause 7: nobody
        // looked is not nothing).
        let (_, directory) = try strandNeverSpawned()
        let said = Said()
        let runner = TeardownRunner(control: RealProcessControl(), root: root,
                                    report: { said.note($0) })
        // The root itself taken away underneath the store: enumeration is what
        // fails, before any record has been judged.
        try FileManager.default.removeItem(at: stage.appendingPathComponent("records"))

        let outcomes = runner.sweepNeverSpawned(records: store)

        #expect(outcomes.isEmpty, "nothing was judged, so nothing is reported as judged")
        #expect(said.spoken.count == 1)
        #expect(said.spoken.first?.contains("never-spawned") == true, """
            and a person is told the pass did not run — spoken: \(said.spoken)
            """)
        #expect(FileManager.default.fileExists(atPath: directory.path),
                "the safe direction is unchanged: a directory nobody could judge stays")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    /// The crash shape: provisioned, record written, launch authorised — and
    /// no spawn ever registered.
    private func strandNeverSpawned() throws -> (id: DispatchID, directory: URL) {
        let id = DispatchID()
        let workspace = try root.provision(for: id)
        let record = DispatchRecord(
            id: id, backend: "helper", task: "work",
            workspace: ResolvedWorkspace(path: workspace.path.path,
                                         identity: workspace.identity),
            provisioned: true)
        _ = try store.write(record)
        _ = try store.launching(id, owner: nil)
        return (id, workspace.path)
    }

    @Test func `a never-spawned provisioned directory is rolled back at startup`() throws {
        let (id, directory) = try strandNeverSpawned()

        _ = runner().sweepNeverSpawned(records: store)

        #expect(!FileManager.default.fileExists(atPath: directory.path), """
            the durable record proves no worker ever held this directory, so the \
            pre-spawn rollback is safe here for exactly the reason it is safe at dispatch
            """)
        #expect(try store.record(id) != nil,
                "the dispatch record itself is history, not litter — it stays")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a record that registered its spawn is not rolled back`() throws {
        // GUARD — green from the skeleton onward, and the line that keeps the
        // pass from becoming the post-spawn teardown it must never be: a
        // worker ran here, so ADR 027 clause 5's gates own this directory.
        let id = DispatchID()
        let workspace = try root.provision(for: id)
        _ = try store.write(DispatchRecord(
            id: id, backend: "helper", task: "work",
            workspace: ResolvedWorkspace(path: workspace.path.path,
                                         identity: workspace.identity),
            provisioned: true))
        _ = try store.launching(id, owner: nil)
        _ = try store.spawned(id, owner: nil)

        _ = runner().sweepNeverSpawned(records: store)

        #expect(FileManager.default.fileExists(atPath: workspace.path.path),
                "a spawned record's directory is never the startup pass's to take")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a directory with no dispatch record is left alone`() throws {
        // GUARD — green from the skeleton onward, and the same rule the
        // condemnation sweep keeps: records prove, names do not. The journey
        // pin for the pre-slice shape of this is
        // APreSpawnRefusalLeavesNoDirectoryJourney's undetached tree.
        let orphan = try root.provision(for: DispatchID())

        _ = runner().sweepNeverSpawned(records: store)

        #expect(FileManager.default.fileExists(atPath: orphan.path.path),
                "no record, no proof, no rollback")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a non-provisioned record cannot vouch for a look-alike directory`() throws {
        // GUARD — green from the skeleton onward. A caller-granted dispatch
        // whose id happens to match a directory at the root proves nothing
        // about that directory: only `provisioned` says cowork made it.
        let id = DispatchID()
        let lookalike = rootURL.appendingPathComponent(id.value, isDirectory: true)
        try FileManager.default.createDirectory(at: lookalike,
                                                withIntermediateDirectories: false)
        _ = try store.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                           workspace: nil))
        _ = try store.launching(id, owner: nil)

        _ = runner().sweepNeverSpawned(records: store)

        #expect(FileManager.default.fileExists(atPath: lookalike.path),
                "an unprovisioned record is not a licence on a name")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a never-spawned record whose directory is already gone is passed over`() throws {
        // GUARD — green from the skeleton onward: the pass checks the
        // directory exists before acting, so a rollback that already happened
        // — at dispatch, or on an earlier startup — is not re-run against a
        // name something else may hold by now.
        let (id, directory) = try strandNeverSpawned()
        let provisioned = ProvisionedWorkspace(
            id: id, path: directory,
            identity: try #require(try store.record(id)?.workspace?.identity))
        #expect(root.rollback(provisioned) == .removed, "staging: the crash was already cleaned")

        let outcomes = runner().sweepNeverSpawned(records: store)

        #expect(!outcomes.contains(.refusedNotCondemned),
                "an already-clean crash is not an outcome to report as a refusal")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
}
