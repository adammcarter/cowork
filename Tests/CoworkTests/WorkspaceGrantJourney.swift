import Foundation
import Testing

/// The journey for `dispatch.start.the_workspace_grant_becomes_the_workers_working_directory`.
///
/// A journey is not a different KIND of test — it is one written to answer a
/// row, driving the built executable over the same stdio a real client uses.
/// It lives here rather than in a harness of its own because everything it
/// needs already exists: `StdioClient` starts the real binary and speaks MCP,
/// and reimplementing either would mean a journey that can pass or fail for
/// reasons that are about the harness rather than about cowork.
///
/// The row's hard claim is not that a worker starts in the right place. It is
/// that a directory renamed away BETWEEN resolution and the spawn does not
/// redirect it, because cowork holds the directory itself and not its name.
/// That cannot be shown by starting a worker and looking — it needs the swap
/// performed inside the window, which is why this races.
@Suite
struct WorkspaceGrantJourney {
    private let stage: URL

    init() throws {
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("journey-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
    }

    private func directory(_ name: String) throws -> URL {
        let url = stage.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func sandbox() throws -> (environment: [String: String], records: URL) {
        let configuration = stage.appendingPathComponent("config.toml")
        try """
        [cli.reporter]
        executable = "/bin/sh"
        args = ["-c", "pwd", "{task}"]
        task_delivery = "argv"
        """.write(to: configuration, atomically: true, encoding: .utf8)
        let records = stage.appendingPathComponent("dispatches-\(UUID().uuidString)")
        return (["COWORK_CONFIG": configuration.path, "COWORK_RECORDS": records.path], records)
    }

    /// macOS answers `/tmp` and the temporary directory through `/private`, so
    /// the child's own `pwd` and our path are the same place spelt two ways.
    private func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func whereItLanded(_ reply: [String: Any]?) -> String {
        let rendered = (reply?["text"] as? String) ?? (reply.map { "\($0)" } ?? "")
        return rendered.components(separatedBy: "--- stdout ---").last?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    @Test func `a worker starts in the directory it was granted`() throws {
        #expect(canaryIsAbsent)
        let granted = try directory("plain")
        let (environment, _) = try sandbox()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "where", "backend": "reporter", "workspace": granted.path]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "seconds": 15]) },
        ], environment: environment)

        let landed = try #require(replies[3]).text
        #expect(real(whereItLanded(["text": landed])) == real(granted.path))
        #expect(landed.contains("workspace: \(granted.path)"),
                "and the grant is on the record, as the path it answered to when opened")
        #expect(canaryIsAbsent)
    }

    @Test func `a directory replaced after resolution does not redirect the worker`() throws {
        #expect(canaryIsAbsent)
        // The swap must land AFTER cowork resolves the grant and BEFORE the
        // child is spawned. Watching the record reach `launching` puts it in
        // that window: `launching` is written by `authorizeLaunch`, which runs
        // after resolution and before the guardian starts. Any earlier and this
        // proves nothing; any later and there is nothing left to redirect.
        let granted = try directory("granted")
        let decoy = try directory("decoy")
        let moved = stage.appendingPathComponent("moved")
        let (environment, records) = try sandbox()

        let swapped = Swapped()
        let watcher = Thread {
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline, !swapped.happened {
                guard let entries = try? FileManager.default
                    .contentsOfDirectory(atPath: records.path) else { usleep(500); continue }
                for entry in entries {
                    let record = records.appendingPathComponent(entry)
                        .appendingPathComponent("record.json")
                    guard let text = try? String(contentsOf: record, encoding: .utf8),
                          text.contains("\"launching\"") else { continue }
                    try? FileManager.default.moveItem(at: granted, to: moved)
                    try? FileManager.default.moveItem(at: decoy, to: granted)
                    swapped.happened = true
                    return
                }
                usleep(500)
            }
        }
        watcher.start()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "where", "backend": "reporter", "workspace": granted.path]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "seconds": 15]) },
        ], environment: environment)

        #expect(swapped.happened, "the swap never landed, so this journey proved nothing")
        let landed = whereItLanded(["text": try #require(replies[3]).text])
        #expect(real(landed) == real(moved.path),
                "the worker follows the directory it was given, not the name it had")
        #expect(real(landed) != real(granted.path),
                "and the decoy now answering to that name gets nothing")
        #expect(canaryIsAbsent)
    }

    @Test func `an absent grant is never called unconfined`() throws {
        #expect(canaryIsAbsent)
        // "Unconfined" describes the worker's AUTHORITY — that it is loose on
        // the machine by grant. Cowork established nothing of the kind. What it
        // did is narrower and is all it may say.
        let (environment, _) = try sandbox()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "where", "backend": "reporter", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "seconds": 15]) },
        ], environment: environment)

        let rendered = try #require(replies[3]).text
        #expect(!rendered.contains("unconfined"))
        #expect(rendered.contains("workspace: none applied"),
                "it says what cowork did, not what the worker may reach")
        #expect(canaryIsAbsent)
    }
}

/// Shared between the racing thread and the test, which is why it is a class.
private final class Swapped: @unchecked Sendable {
    var happened = false
}
