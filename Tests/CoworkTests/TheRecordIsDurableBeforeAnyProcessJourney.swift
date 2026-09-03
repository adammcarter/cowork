//: @use-case:dispatch.start.the_record_is_durable_before_any_process_exists
import Foundation
import Testing

/// The journey for `dispatch.start.the_record_is_durable_before_any_process_exists`.
///
/// The ordering is the whole row: the record is written down before a worker
/// exists and before the caller is given an identifier. An identifier handed out
/// on the strength of a write that did not happen names a dispatch no reader can
/// find, and a worker started before its record is one nothing can later account
/// for.
///
/// It is proved by asking the WORKER, which is the only witness that can speak
/// from inside the window. The worker looks for its own record the instant it
/// starts, and finding it there settles the ordering against the spawn — which
/// happens before the identifier is returned, so one observation covers both.
///
/// Two of the row's outcomes are deliberately absent here. Whether a flush
/// reached the DEVICE, and what happens when a record is visible but its flush
/// did not complete, are only reachable through the store's injected flush
/// outcome: a directory flush fails on a failing device, and the filesystems
/// that cannot promise one are not the filesystem these tests run on. The unit
/// tests hold those; a journey that claimed them would be claiming a
/// measurement nobody took.
@Suite
struct TheRecordIsDurableBeforeAnyProcessJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private var records: String { stage.path("dispatches") }

    @Test func `the worker finds its own record already written down`() throws {
        // The records path travels as an ordinary declared entry, because
        // cowork's own namespace is protected against configuration. The
        // dispatch identifier arrives on its own: cowork marks every worker
        // with it, so the worker can name the record it is looking for without
        // being told which one it is.
        let script = try stage.script("witness", """
        if [ -f "$RECORDS_DIR/$COWORK_DISPATCH_ID/record.json" ]; then
          echo 'MY-RECORD-WAS-ALREADY-THERE'
        else
          echo "NO-RECORD-YET: $RECORDS_DIR/$COWORK_DISPATCH_ID"
        fi
        """)
        let environment = try stage.configured("""
        [cli.witness]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"

        [cli.witness.env]
        RECORDS_DIR = "\(records)"

        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "look for yourself", "backend": "witness",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let said = spokenOnStdout(try #require(replies[3]).text)
        #expect(said.contains("MY-RECORD-WAS-ALREADY-THERE"),
                "the record was durable before the process it names existed")
    }

    @Test func `a persistence fault comes back as a fault, never as an acknowledgement`() throws {
        let environment = try stage.configured(
            stage.backend("helper", running: try stage.script("helper", "echo ran")))

        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                       ofItemAtPath: records) }

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in
                // Made unwritable here rather than up front, because cowork
                // creates its store and takes its lease before it serves
                // anything: a store it could not make at all is a different
                // refusal, and this row is about the write that fails once
                // work is already being accepted.
                try? FileManager.default.setAttributes([.posixPermissions: 0o500],
                                                       ofItemAtPath: self.records)
                return .call(id: 2, "dispatch_start",
                             ["intent": "a journey dispatch", "task": "record me", "backend": "helper", "workspace": NSNull()])
            },
        ], environment: environment)

        let answer = try #require(replies[2])
        #expect(answer.isError, "a dispatch that could not be written down is not accepted")
        #expect(answer.text.hasPrefix("fault: "), "cowork failed at its own job")
        #expect(answer.text.contains("the dispatch could not be recorded"))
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

    /// Every dispatch identifier the records root currently points at through a
    /// live-mirror monitor token, and whether that identifier names a record.
    ///
    /// The token file is named by a digest and CONTAINS the identifier, so this
    /// reads the identifier out rather than off the filename — which is also
    /// what the monitor itself does when it resolves one.
    private func monitored() throws -> [String: Bool] {
        let root = URL(fileURLWithPath: records)
        let monitors = root.appendingPathComponent(".monitors")
        guard FileManager.default.fileExists(atPath: monitors.path) else { return [:] }
        var named: [String: Bool] = [:]
        for entry in try FileManager.default.contentsOfDirectory(atPath: monitors.path) {
            let id = try String(contentsOf: monitors.appendingPathComponent(entry),
                                encoding: .utf8)
            named[id] = FileManager.default.fileExists(
                atPath: root.appendingPathComponent(id)
                    .appendingPathComponent("record.json").path)
        }
        return named
    }

    /// **A dispatch that could not be recorded leaves nothing behind that names
    /// it.**
    ///
    /// The caller-visible half of this rule is delivered twice — the catch
    /// around `admit`, and `authorizeLaunch` answering `persistenceFault` for a
    /// record nobody wrote — and both render through the same one prefix, so the
    /// arm above passes whether or not the first gate throws. What the FIRST
    /// gate uniquely prevents is a side effect: with it cut, cowork mints a
    /// fresh identifier for the dispatch it just failed to record and prepares
    /// that identifier's live mirror, planting a monitor token in cowork's own
    /// root for a dispatch no reader can ever find. The second gate stops the
    /// launch a moment later and never takes the token back.
    ///
    /// A monitor token is a durable instruction to a later process: `status`
    /// renders one for any dispatch that has not ended, and running it resolves
    /// the token to an identifier. One naming a dispatch that was never admitted
    /// is litter nothing can attribute and nothing will ever clean up, because
    /// the sweep that removes it runs off the record that does not exist.
    ///
    /// The live dispatch above it is the control. Without it, "no token was
    /// added" is satisfied by a build that writes no tokens at all, and this
    /// would assert on an empty world.
    @Test func `a dispatch that could not be recorded leaves nothing behind that names it`()
        throws
    {
        let alive = stage.path("the-live-one")
        let environment = try stage.configured(
            stage.backend("patient", running: try stage.script("patient", """
            echo $$ > '\(alive)'
            sleep 30
            """))
            + stage.backend("helper", running: try stage.script("helper", "echo ran")))

        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                       ofItemAtPath: records) }

        let whileLive = Box<[String: Bool]>()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            // A dispatch that IS recorded, and whose worker is still running —
            // so its own monitor token is on disk and has not been swept.
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "stay up", "backend": "patient", "workspace": NSNull()]) },
            { [self] _ in
                whileLive.value = try? monitored()
                // Made unwritable only now, for the reason the arm above gives:
                // a store cowork could not make at all is a different refusal.
                // `.monitors` already exists and keeps its own mode, so the
                // write this arm is about is one the filesystem still permits.
                try? FileManager.default.setAttributes([.posixPermissions: 0o500],
                                                       ofItemAtPath: self.records)
                return .call(id: 3, "dispatch_start",
                             ["intent": "a journey dispatch", "task": "record me", "backend": "helper",
                              "workspace": NSNull()])
            },
        ], environment: environment)

        let orphans = processesRecorded(in: alive)
        defer { for pid in orphans { kill(pid, SIGKILL) } }
        try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                              ofItemAtPath: records)

        let live = try #require(whileLive.value, "the records root could not be read at all")
        let running = identifier(replies[2])
        try #require(live == [running: true], """
            the live dispatch left no monitor token naming its own record, so this build writes \
            none at all and the assertion below would pass on an empty world: \(live)
            """)

        let refused = try #require(replies[3])
        try #require(refused.isError, "the dispatch that could not be written down was accepted")
        try #require(refused.text.contains("the dispatch could not be recorded"), """
            the second dispatch failed for something other than persistence, so nothing here is \
            about a record that could not be written: \(refused.text)
            """)

        let after = try monitored()
        #expect(after.filter { !$0.value }.isEmpty, """
            a dispatch cowork refused because it could not be recorded left an instruction in \
            cowork's own root naming a dispatch that does not exist. An identifier was minted on \
            the strength of a write that did not happen, and acted on: \(after)
            """)
        #expect(after == live, """
            the refused dispatch changed what the records root points at: \(after) where the \
            live dispatch alone had left \(live)
            """)
    }

    @Test func `a record whose owner never came back is settled rather than left running`()
        throws
    {
        // The first process is stopped where it stands, so nothing of its
        // departure runs and it leaves exactly what a power cut would: a record
        // saying `running` with nobody behind it. What the next process makes
        // of that is the outcome under test.
        let alive = stage.path("the-orphan")
        let environment = try stage.configured(
            stage.backend("patient", running: try stage.script("patient", """
            echo $$ > '\(alive)'
            sleep 30
            """)))

        let first = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "outlive your owner", "backend": "patient",
                          "workspace": NSNull()]) },
        ], environment: environment)
        let id = identifier(first[2])

        let orphans = processesRecorded(in: alive)
        defer { for pid in orphans { kill(pid, SIGKILL) } }
        #expect(!orphans.isEmpty, "no worker was ever started, so nothing was orphaned")

        let second = try ask([
            .initialize,
            .initialized,
            .call(id: 2, "dispatch_status", ["id": id]),
        ], environment: environment)

        let status = try #require(second[2]).text
        #expect(!status.contains("state: running"), "it is not still reported as in flight")
        #expect(status.contains("verdict: cancelled"),
                "owner loss is an orchestrator event, not a worker outcome")
        #expect(status.contains("diagnostic: owner-lost"),
                "and the record says what happened to it rather than implying somebody watched")
    }
}
//: @use-case:end dispatch.start.the_record_is_durable_before_any_process_exists
