import Foundation
import Testing

/// The journey for
/// `dispatch.workspace.cowork_chooses_the_location_and_a_caller_named_path_is_refused`.
///
/// Provisioning deliberately gives the caller no pathname input: cowork mints
/// the dispatch, makes one directory under its own records root, records that
/// fact, and only then tells the caller where the worker ran. The refusal and
/// the successful run both go through the built server so the evidence covers
/// the served argument, record minting, filesystem, spawn, and rendered reply.
@Suite
struct CoworkChoosesTheProvisionedLocationJourney {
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
        [cli.location]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"

        """)
    }

    private func directories(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter {
            try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }.map(\.lastPathComponent).sorted()
    }

    private func entries(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    private func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    @Test func `a caller cannot name the location cowork will provision`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))
        let callerNamed = URL(fileURLWithPath: stage.path("caller-named"), isDirectory: true)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "work", "backend": "location",
                          "workspace": callerNamed.path, "provision": true]) },
        ], environment: try configured())

        let refusal = try #require(replies[2])
        #expect(refusal.isError)
        #expect(refusal.text.hasPrefix("refused: "))
        #expect(refusal.text.contains("provision chooses cowork's workspace"),
                "the caller is told why its location cannot be combined with provisioning")
        #expect(dispatchDirectories(under: records).isEmpty,
                "the refusal happens before an identifier or record is minted")
        #expect(!FileManager.default.fileExists(atPath: callerNamed.path),
                "the caller-named path is not opened or created")
        #expect(try entries(in: workspaces) == ["quarantine", "reclaiming"],
                "only the workspace protocol's own empty bookkeeping directories exist")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }

//: @use-case:dispatch.workspace.an_endpoint_refuses_provisioning_before_anything_is_created
    @Test func `an endpoint refuses a directory because it starts no local worker`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "work", "backend": "omlx/qwen",
                          "workspace": NSNull(), "provision": true]) },
        ], environment: try configured())

        let refusal = try #require(replies[2])
        #expect(refusal.isError)
        #expect(refusal.text.hasPrefix("refused: "))
        #expect(refusal.text.contains("starts none"),
                "the refusal says an endpoint starts no local worker")
        #expect(refusal.text.contains("null workspace"),
                "the refusal names the supported no-directory request")
        #expect(dispatchDirectories(under: records).isEmpty,
                "the endpoint refusal happens before an identifier or record is minted")
        #expect(try entries(in: workspaces) == ["quarantine", "reclaiming"],
                "the endpoint refusal creates no provisioned directory")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }
//: @use-case:end dispatch.workspace.an_endpoint_refuses_provisioning_before_anything_is_created

    @Test func `cowork creates the recorded location before the worker enters it`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "report your own location", "backend": "location",
                          "workspace": NSNull(), "provision": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "status", ["id": identifier(replies[2])]) },
        ], environment: try configured())

        let accepted = try #require(replies[2])
        #expect(!accepted.isError)
        let id = identifier(accepted)
        let expected = workspaces.appendingPathComponent(id, isDirectory: true)
        #expect(id.hasPrefix("d_"))
        #expect(!accepted.text.contains(workspaces.path),
                "the acknowledgement returns the identifier, not a caller-chosen pathname")

        let ending = try #require(replies[3])
        #expect(!ending.isError)
        let record = ending.text
        #expect(record.contains("state: succeeded"), "the pwd worker completed successfully")
        #expect(record.contains("workspace: \(expected.path)"),
                "the caller learns cowork's choice from the recorded dispatch")
        let status = try #require(replies[4]).text
        #expect(status.contains("workspace: \(expected.path)"),
                "status reads the provisioned path back from the durable record")
        let workerPath = spokenOnStdout(record)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(real(workerPath) == real(expected.path),
                "the worker's own pwd is the provisioned directory recorded for this id")
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: expected.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue,
                "the recorded path exists as a directory by the time the caller learns it")
        #expect(try directories(in: workspaces) == [id, "quarantine", "reclaiming"].sorted(),
                "cowork made exactly one provisioned directory, under its own root")
        #expect(!FileManager.default.fileExists(atPath: canary))
    }
}
