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
                          "workspace": NSNull(), "provision": true]) },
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
}
