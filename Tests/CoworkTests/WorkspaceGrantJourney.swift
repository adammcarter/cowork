import Darwin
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

    /// A worker whose first act would disclose the task into `sentinel`.
    private func markerSandbox(writing sentinel: URL)
        throws -> (environment: [String: String], records: URL) {
        let worker = stage.appendingPathComponent("marker.sh")
        try """
        printf '%s\\n' "$1" > '\(sentinel.path)'
        """.write(to: worker, atomically: true, encoding: .utf8)
        let configuration = stage.appendingPathComponent("marker-config.toml")
        try """
        [cli.marker]
        executable = "/bin/sh"
        args = ["\(worker.path)", "{task}"]
        task_delivery = "argv"
        """.write(to: configuration, atomically: true, encoding: .utf8)
        let records = stage.appendingPathComponent("marker-dispatches")
        return (["COWORK_CONFIG": configuration.path, "COWORK_RECORDS": records.path], records)
    }

    /// macOS answers `/tmp` and the temporary directory through `/private`, so
    /// the child's own `pwd` and our path are the same place spelt two ways.
    private func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func identity(of directory: URL) throws -> (device: UInt64, inode: UInt64) {
        var attributes = stat()
        try #require(stat(directory.path, &attributes) == 0,
                     "could not stat \(directory.path): errno \(errno)")
        return (UInt64(UInt32(bitPattern: attributes.st_dev)), UInt64(attributes.st_ino))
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "where", "backend": "reporter", "workspace": granted.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 15]) },
        ], environment: environment)

        let landed = try #require(replies[3]).text
        #expect(real(whereItLanded(["text": landed])) == real(granted.path))
        #expect(landed.contains("workspace: \(granted.path)"),
                "and the grant is on the record, as the path it answered to when opened")
        #expect(canaryIsAbsent)
    }

    @Test func `an unusable grant is refused before the task is disclosed`() throws {
        #expect(canaryIsAbsent)
        let missing = stage.appendingPathComponent("missing")
        let plainFile = stage.appendingPathComponent("plain-file")
        try "not a directory".write(to: plainFile, atomically: true, encoding: .utf8)
        let sentinel = stage.appendingPathComponent("task-reached-worker")
        let (environment, records) = try markerSandbox(writing: sentinel)

        for (path, cause) in [(missing, "unreachable"), (plainFile, "notADirectory")] {
            let replies = try ask([
                .initialize,
                .initialized,
                .call(id: 2, "dispatch_start",
                      ["intent": "a journey dispatch", "task": "must-not-be-disclosed", "backend": "marker",
                       "workspace": path.path]),
            ], environment: environment)

            let refusal = try #require(replies[2])
            #expect(refusal.isError, "the unusable grant was accepted: \(refusal.text)")
            #expect(refusal.text.hasPrefix("refused: unusable workspace:"),
                    "the caller did not receive the workspace refusal: \(refusal.text)")
            #expect(refusal.text.contains(cause),
                    "the refusal lost the kind of unusable grant: \(refusal.text)")
            #expect(refusal.text.contains(path.path),
                    "the refusal did not name the caller's grant: \(refusal.text)")
            #expect(!FileManager.default.fileExists(atPath: sentinel.path),
                    "the marker worker received the task before the refusal")
            #expect(dispatchDirectories(under: records).isEmpty,
                    "a refused unusable grant minted a dispatch record")
            #expect(canaryIsAbsent)
        }
    }

    @Test func `a directory replaced after resolution does not redirect the worker`() throws {
        #expect(canaryIsAbsent)
        // The swap must land AFTER cowork resolves the grant and BEFORE the
        // child is spawned. Outside that window this journey discriminates
        // nothing: too early and cowork resolves the decoy, so a build holding
        // the NAME and one holding the DIRECTORY both land in the same place;
        // too late and the rename is already done by the time the child runs
        // `pwd`, so both again agree.
        //
        // `queued` is the earliest state provably inside it. The grant is
        // resolved before the record is minted — the minted record already
        // carries the device and inode, which it could not do otherwise — and
        // the spawn is four states later. That leaves the whole of the
        // `launching` write between the sighting and the child, and a record
        // generation is four `F_FULLFSYNC` calls, each a whole-drive cache
        // flush. So the window WIDENS with exactly the load that used to close
        // it, which is the property this needs and the reason `launching` was
        // the wrong seam: it is written immediately before the guardian starts,
        // so the watcher was racing the spawn with nothing in between, and lost
        // under load — landing the rename after the child had already answered.
        //
        // Watching too early needs no clock to catch it either: a swap that
        // beat the resolution would have cowork open the decoy, and the record
        // assertions below — which read the identity cowork actually opened —
        // fail. The two ends of the window are guarded by two different
        // assertions, and neither of them is a stopwatch.
        let granted = try directory("granted")
        let decoy = try directory("decoy")
        let moved = stage.appendingPathComponent("moved")
        let (environment, records) = try sandbox()

        // No clock on the watch. The window it is waiting for is opened by the
        // real binary, and under a loaded suite every record write queues behind
        // a whole-drive flush — so a deadline here would bound the WATCHER and
        // expire with `launching` still on its way, failing on the swap rather
        // than on the rule. What ends the watch is the conversation ending,
        // because after that there is no window left to catch.
        let swapped = watchRecords(under: records, forText: "\"state\":\"queued\"",
                                   seconds: nil) {
            try? FileManager.default.moveItem(at: granted, to: moved)
            try? FileManager.default.moveItem(at: decoy, to: granted)
        }
        defer { swapped.release() }

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "where", "backend": "reporter", "workspace": granted.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 15]) },
        ], environment: environment)
        swapped.release()

        // Reading the catch is also what orders the swap against everything
        // below: it is published under the same lock, after the move ran.
        #expect(swapped.text != nil, "the swap never landed, so this journey proved nothing")
        let landed = whereItLanded(["text": try #require(replies[3]).text])
        #expect(real(landed) == real(moved.path),
                "the worker follows the directory it was given, not the name it had")
        #expect(real(landed) != real(granted.path),
                "and the decoy now answering to that name gets nothing")

        // Status and wait expose the recorded path but not its identity. The
        // durable record is the external surface that carries the device and
        // inode, so read it after the real binary has settled the dispatch.
        let record = try #require(storedRecord(identifier(replies[2]), under: records))
        let recordedDevice = try #require(record["workspaceDevice"] as? NSNumber)
        let recordedInode = try #require(record["workspaceInode"] as? NSNumber)
        let movedIdentity = try identity(of: moved)
        let decoyIdentity = try identity(of: granted)
        #expect(recordedDevice.uint64Value == movedIdentity.device)
        #expect(recordedInode.uint64Value == movedIdentity.inode,
                "the record names the directory cowork opened, wherever it moved")
        #expect(recordedDevice.uint64Value != decoyIdentity.device
                || recordedInode.uint64Value != decoyIdentity.inode,
                "the record took the identity of the decoy now answering to the old name")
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "where", "backend": "reporter", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 15]) },
        ], environment: environment)

        let rendered = try #require(replies[3]).text
        #expect(!rendered.contains("unconfined"))
        #expect(rendered.contains("workspace: none applied"),
                "it says what cowork did, not what the worker may reach")
        #expect(canaryIsAbsent)
    }
}
