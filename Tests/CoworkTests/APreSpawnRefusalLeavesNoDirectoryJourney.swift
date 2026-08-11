import CoworkKit
import Foundation
import Testing

/// The journey for
/// `dispatch.workspace.a_refusal_before_the_worker_starts_leaves_nothing_behind`.
///
/// A missing executable reaches the real spawn seam after cowork has persisted
/// the dispatch and provisioned its directory. The failed dispatch must keep
/// the launch failure as its cause while rolling that directory all the way
/// back out of the live, quarantine, and reclaiming namespaces.
@Suite
struct APreSpawnRefusalLeavesNoDirectoryJourney {
    private let stage: JourneyStage
    private let records: URL
    private let workspaces: URL
    private let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
        workspaces = records.appendingPathComponent("workspaces", isDirectory: true)
    }

    private func configured() throws -> [String: String] {
        try stage.configured("""
        [cli.absent]
        executable = "\(stage.path("no-such-worker"))"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)
    }

    private func entries(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    private func directories(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter {
            try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }.map(\.lastPathComponent).sorted()
    }

    @Test func `a spawn failure rolls the provisioned directory back completely`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        #expect(!FileManager.default.fileExists(atPath: stage.path("no-such-worker")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "never delivered", "backend": "absent",
                          "workspace": "provisioned"]) },
        ], environment: try configured())

        let failure = try #require(replies[2])
        #expect(failure.isError)
        #expect(failure.text.hasPrefix("fault: "))
        #expect(failure.text.contains("the worker could not be started"),
                "the spawn remains the reported cause; rollback does not replace it")

        let recordDirectories = dispatchDirectories(under: records)
        #expect(recordDirectories.count == 1,
                "the pre-spawn record remains as evidence even though no worker existed")
        let id = try #require(recordDirectories.first).lastPathComponent
        #expect(!FileManager.default.fileExists(
            atPath: workspaces.appendingPathComponent(id, isDirectory: true).path),
            "the directory made for the worker that never spawned was rolled back")
        #expect(try directories(in: workspaces) == ["quarantine", "reclaiming"],
                "no provisioned directory remains in the live workspace namespace")
        #expect(try entries(in: workspaces.appendingPathComponent("quarantine")).isEmpty,
                "rollback leaves nothing stranded in quarantine")
        #expect(try entries(in: workspaces.appendingPathComponent("reclaiming")).isEmpty,
                "rollback completes deletion rather than leaving a reclaim in flight")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

    /// One observation taken from inside the conversation, carried out to the
    /// assertion — a fact about a moment cannot be re-read once the moment has
    /// gone.
    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var held: Value?
        var value: Value? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }

    @Test func `a stranded never-spawned tree is gone before cowork serves anything`() throws {
        // The CALL SITE, driven end to end: everything the unit suite proves
        // about the pass is worthless if the built binary never runs it, and
        // deleting that one line left every other test green.
        //
        // And its ORDERING, which is why the observation is taken
        // mid-conversation rather than after the exit. `everSpawned` is
        // written only once `posix_spawn` has returned, so a pass running
        // beside a dispatch this run is accepting can read a record caught
        // mid-launch as one whose worker never existed, and reclaim the tree
        // under a live worker — milliseconds wide, and exactly the class
        // ADR 027 clause 5 exists to prevent. Startup reconciliation is about
        // a PREVIOUS run's records and has no business overlapping the work
        // this one is taking on, so it completes before the transport serves.
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        let store = try FileSystemDispatchRecords(root: records)
        let root = try WorkspaceRoot(at: workspaces)

        let id = DispatchID(value: "d_STARTUP_NEVER_SPAWNED")
        let workspace = try root.provision(for: id)
        _ = try store.write(DispatchRecord(
            id: id, backend: "absent", task: "work",
            workspace: ResolvedWorkspace(path: workspace.path.path,
                                         identity: workspace.identity),
            provisioned: true))
        // Launch authorised, spawn never registered: the crash window this
        // pass exists for.
        _ = try store.launching(id, owner: nil)

        let whenServing = Box<Bool>()
        _ = try converse([
            { _ in .initialize },
            // Reached only once the initialize RESULT has come back, so the
            // transport is serving by definition.
            { _ in
                whenServing.value = FileManager.default.fileExists(atPath: workspace.path.path)
                return .initialized
            },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(whenServing.value == false, """
            the first answer a caller can get is already behind the pass — so no dispatch \
            this run accepts can be caught mid-launch by reconciliation of the last one's
            """)
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

//: @use-case:dispatch.workspace.a_crash_mid_reclaim_is_finished_on_the_next_start
    @Test func `startup sweeps only workspace trees its durable records justify`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let environment = try configured()
        let root = try WorkspaceRoot(at: workspaces)
        let quarantine = workspaces.appendingPathComponent("quarantine", isDirectory: true)
        let reclaiming = workspaces.appendingPathComponent("reclaiming", isDirectory: true)

        let matching = try root.provision(for: DispatchID(value: "d_STARTUP_MATCH"))
        let matchingStranded = quarantine
            .appendingPathComponent("\(matching.id.value)-crash", isDirectory: true)
        try "remove only this recorded tree".write(
            to: matching.path.appendingPathComponent("canary"),
            atomically: true, encoding: .utf8)
        try FileManager.default.moveItem(at: matching.path, to: matchingStranded)

        let mismatching = try root.provision(for: DispatchID(value: "d_STARTUP_MISMATCH"))
        let createdTree = URL(fileURLWithPath: stage.path("recorded-created-tree"),
                              isDirectory: true)
        try FileManager.default.moveItem(at: mismatching.path, to: createdTree)
        try FileManager.default.createDirectory(at: mismatching.path,
                                                withIntermediateDirectories: false)
        let strangerCanary = mismatching.path.appendingPathComponent("canary")
        try "keep the stranger".write(to: strangerCanary, atomically: true, encoding: .utf8)
        let mismatchingStranded = quarantine
            .appendingPathComponent("\(mismatching.id.value)-crash", isDirectory: true)
        try FileManager.default.moveItem(at: mismatching.path, to: mismatchingStranded)

        let unrecorded = reclaiming.appendingPathComponent("unrecorded", isDirectory: true)
        try FileManager.default.createDirectory(at: unrecorded,
                                                withIntermediateDirectories: false)
        let unrecordedCanary = unrecorded.appendingPathComponent("canary")
        try "keep the unrecorded tree".write(to: unrecordedCanary,
                                             atomically: true, encoding: .utf8)

        let undetached = try root.provision(for: DispatchID(value: "d_STARTUP_UNDETACHED"))

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, sweeps, and exits cleanly")
        #expect(!FileManager.default.fileExists(atPath: matchingStranded.path),
                "the matching quarantine identity is condemned and removed at startup")
        #expect(!FileManager.default.fileExists(atPath: mismatchingStranded.path))
        #expect(try String(contentsOf: strangerCanary, encoding: .utf8) == "keep the stranger",
                "the mismatching quarantine identity is repaired, never deleted")
        #expect(FileManager.default.fileExists(atPath: createdTree.path),
                "the recorded creation identity survives beside the repaired stranger")
        #expect(try String(contentsOf: unrecordedCanary, encoding: .utf8)
                == "keep the unrecorded tree",
                "membership in reclaiming is not authority to delete")
        #expect(FileManager.default.fileExists(atPath: undetached.path.path),
                "a live name that was never detached stays on the safe side of the sweep")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }
//: @use-case:end dispatch.workspace.a_crash_mid_reclaim_is_finished_on_the_next_start
}
