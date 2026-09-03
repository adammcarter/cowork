@testable import CoworkKit
import Foundation
import Testing

/// The handle joins the record WITHOUT moving what the bytes claim to be.
///
/// **Why this is a compatibility test and not a round-trip test.** Six cowork
/// servers on older builds read the same `~/.cowork/dispatches` store for
/// `list` and `status` while this one writes to it. A field added with a
/// version bump would make every record this build seals unreadable to all of
/// them; a field added as REQUIRED would do the same to this build's reader the
/// moment it met a record from before the field existed. So the rule is stated
/// in both directions and pinned by bytes going each way:
///
/// ```
///   old bytes → new reader   an absent handle is history, read as `nil`
///   new bytes → old reader   an unknown key is ignored, and the version
///                            has not moved, so nothing refuses them
/// ```
@Suite
struct AStoredHandleIsIgnorableByOlderReadersTests {
    private let root: URL
    private let store: FileSystemDispatchRecords

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("stored-handle-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
    }

    // MARK: Old bytes, new reader

    /// A REAL `record.json`, taken off the user's own store on 2026-09-02 and
    /// scrubbed of its prose, its paths and its session identifiers — never of
    /// its keys, its types or its version.
    ///
    /// It is one of the 187 codex-family records the audit found: sealed by a
    /// build that had no handle field, carrying `continuation_field =
    /// "thread_id"` in the fingerprint it froze, and holding no handle at all.
    /// A fixture written by hand would describe what this build believes an old
    /// record looks like; this one describes what one IS.
    private static let sealedByAnOlderBuild = #"""
    {
      "backend": "codex",
      "captureDetail": "g_A76303B1-D558-46F0-A86E-31B4D0506E9D",
      "captureState": "sealed",
      "configurationSnapshotRevision": "cw-snapshot-1-96189ea9e1d27fb9",
      "containment": "clean",
      "continuation": {
        "attempt": {
          "handleSent": "01a06370-4a76-74c2-8308-3787fa78f4da",
          "predecessor": "d_4D4741AE-9F13-4E41-82DF-9BDC8C4825FB"
        },
        "fingerprint": {
          "arguments": [
            "exec",
            "--json",
            "--ignore-user-config",
            "--dangerously-bypass-approvals-and-sandbox",
            "--skip-git-repo-check"
          ],
          "backend": "codex",
          "continuationField": "thread_id",
          "environmentCommitments": {},
          "executable": "/SCRUBBED/codex",
          "executableDigest": "sha256:f4a74117b8142cda581c95ff753abf4508b5636d89682c1ed77e4a9249af8963",
          "modelArguments": [],
          "resumeArguments": ["resume", "{resume}"],
          "taskDelivery": "stdin_raw",
          "workspaceArguments": ["-C", "{workspace}"]
        },
        "witness": "proven"
      },
      "everSpawned": true,
      "generation": 6,
      "id": "d_473953A0-A593-4E24-9C82-3736EFFDFFCD",
      "origin": {
        "agentSession": {
          "nativeSessionID": "00000000-0000-0000-0000-000000000000",
          "providerID": "claude"
        },
        "launcherCommand": "claude",
        "launcherProcessID": 1,
        "processID": 2,
        "startedAt": {"microseconds": 606154, "seconds": 1788373998},
        "terminal": "ttys000",
        "workingDirectory": "/SCRUBBED"
      },
      "output": {
        "standardError": {"droppedBytes": 0, "isValidText": true, "redactions": 0, "text": "SCRUBBED"},
        "standardOutput": {"droppedBytes": 0, "isValidText": true, "redactions": 0, "text": "SCRUBBED"}
      },
      "owner": "e_E3D11BF3-EE07-4B71-92B7-095D628FCD42",
      "parent": "s_D9E45C8B-FD7D-4B59-A4FD-5BC412FE9F77",
      "provisioned": false,
      "root": "s_D9E45C8B-FD7D-4B59-A4FD-5BC412FE9F77",
      "route": "exact_cli",
      "sawEOF": "yes",
      "settlement": "complete",
      "state": "succeeded",
      "tags": ["Resume audit"],
      "task": "SCRUBBED: a real codex dispatch, kept whole for its shape",
      "usageSource": "cli.usage_not_supported",
      "verdictDiagnostics": ["SCRUBBED"],
      "verdictState": "succeeded",
      "verdictStrength": "exit_code_only",
      "version": 11,
      "workspaceDevice": 16777234,
      "workspaceInode": 98851260,
      "workspacePath": "/SCRUBBED/workspaces/d_4D4741AE-9F13-4E41-82DF-9BDC8C4825FB"
    }
    """#

    private static let sealedID = DispatchID(value: "d_473953A0-A593-4E24-9C82-3736EFFDFFCD")

    private func planting(_ bytes: String, as id: DispatchID) throws {
        let directory = root.appendingPathComponent(id.value)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(bytes.utf8).write(to: directory.appendingPathComponent("record.json"))
    }

    @Test func `reads a record sealed before the handle existed`() throws {
        try planting(Self.sealedByAnOlderBuild, as: Self.sealedID)

        let record = try #require(try store.record(Self.sealedID),
                                  "a record from the user's own store must still read")

        #expect(record.continuationHandle == nil, """
        absence is HISTORY. The build that wrote these bytes never looked for a handle, and \
        reading anything else out of the silence would be cowork inventing a capability
        """)
        #expect(record.continuation?.field == "thread_id",
                "and everything the old bytes DID carry is still there")
        #expect(record.state == .succeeded)
        #expect(record.tags == ["Resume audit"])
        #expect(record.intent == nil,
                "this record was sealed by `resume` with an intent that never reached it")
    }

    @Test func `still finds an older record's handle in the transcript it settled`() throws {
        // The fallback, at the door. A record with no stored handle is not a
        // dispatch that issued none: every claude row on every disk left its
        // handle in the retained transcript, and six other servers are reading
        // those bytes right now.
        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "agent", task: "work", workspace: nil)
            .settled(as: Verdict(state: .succeeded, diagnostics: [], strength: .exitCodeOnly),
                     with: RetainedOutput(standardOutput:
                        Transcript(text: "{\"session_id\":\"S-IN-THE-TRANSCRIPT\"}"))))

        let record = try #require(try store.record(id))

        #expect(ContinuationHandle.read("session_id", stored: record.continuationHandle,
                                        from: record.output) == "S-IN-THE-TRANSCRIPT")
    }

    // MARK: New bytes, old reader

    /// What an OLDER build's decoder demanded of these bytes: the keys it read
    /// without `decodeIfPresent`, and nothing this slice added.
    ///
    /// Written out rather than derived from the type under test, because a
    /// build cannot be its own witness about what a build before it required.
    private struct AnOlderReader: Decodable {
        let version: Int
        let id: String
        let backend: String
        let task: String
        let state: String
    }

    /// An origin, so the record is stamped the version THIS build writes for a
    /// complete one — the version the handle must not move.
    private static let origin = DispatchOrigin(
        processID: 900, startedAt: ProcessStartTime(seconds: 41, microseconds: 73),
        launcherProcessID: 800, launcherCommand: "zsh", terminal: "ttys004",
        tmuxPane: nil, workingDirectory: "/work")

    private func sealedWithAHandle() throws -> (id: DispatchID, stored: [String: Any]) {
        let id = DispatchID()
        // A COMPLETE record of the kind this build writes — it names the
        // snapshot that admitted it and the origin that accepted it — so the
        // version it is stamped with is the one production stamps, and the
        // claim below is about the handle rather than about a partial fixture.
        try store.write(DispatchRecord(id: id, backend: "agent", task: "work", workspace: nil,
                                       configurationSnapshotRevision: "cw-snapshot-1-fixture",
                                       origin: Self.origin)
            .carrying(continuationHandle: "T-FRESHLY-CAPTURED"))
        let bytes = try Data(contentsOf: root.appendingPathComponent(id.value)
            .appendingPathComponent("record.json"))
        let object = try JSONSerialization.jsonObject(with: bytes)
        return (id, try #require(object as? [String: Any], "record.json is not an object"))
    }

    @Test func `writes the handle without moving what the bytes claim to be`() throws {
        let sealed = try sealedWithAHandle()

        #expect(sealed.stored["continuationHandle"] as? String == "T-FRESHLY-CAPTURED",
                "the handle is the record's own field, not something derived at read time")
        #expect(sealed.stored["version"] as? Int == DispatchRecord.versionThatCarriesOrigin, """
        AND THE VERSION HAS NOT MOVED. Six servers on older builds read this same store; a \
        bump here makes every record this build seals unreadable to all of them
        """)
    }

    @Test func `is decoded by a reader that never heard of it`() throws {
        let sealed = try sealedWithAHandle()
        let bytes = try Data(contentsOf: root.appendingPathComponent(sealed.id.value)
            .appendingPathComponent("record.json"))

        let older = try JSONDecoder().decode(AnOlderReader.self, from: bytes)

        #expect(older.id == sealed.id.value)
        #expect(older.backend == "agent")
        #expect(older.version == DispatchRecord.versionThatCarriesOrigin)
    }

    @Test func `reads back a record whose handle was stripped out from under it`() throws {
        // The other half of the same rule, and the one a future slice is most
        // likely to break: a build that made the key REQUIRED would pass every
        // test above and refuse every record on the disk.
        let sealed = try sealedWithAHandle()
        var without = sealed.stored
        without["continuationHandle"] = nil
        try JSONSerialization.data(withJSONObject: without)
            .write(to: root.appendingPathComponent(sealed.id.value)
                .appendingPathComponent("record.json"))

        let record = try #require(try store.record(sealed.id))

        #expect(record.continuationHandle == nil)
        #expect(record.backend == "agent")
    }
}
