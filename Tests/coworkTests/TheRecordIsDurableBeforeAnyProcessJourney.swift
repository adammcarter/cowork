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
            { _ in .call(id: 2, "dispatch",
                         ["task": "look for yourself", "backend": "witness",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 30]) },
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
                return .call(id: 2, "dispatch",
                             ["task": "record me", "backend": "helper", "workspace": NSNull()])
            },
        ], environment: environment)

        let answer = try #require(replies[2])
        #expect(answer.isError, "a dispatch that could not be written down is not accepted")
        #expect(answer.text.hasPrefix("fault: "), "cowork failed at its own job")
        #expect(answer.text.contains("the dispatch could not be recorded"))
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
            { _ in .call(id: 2, "dispatch",
                         ["task": "outlive your owner", "backend": "patient",
                          "workspace": NSNull()]) },
        ], environment: environment)
        let id = try #require(first[2]).text

        let orphans = processesRecorded(in: alive)
        defer { for pid in orphans { kill(pid, SIGKILL) } }
        #expect(!orphans.isEmpty, "no worker was ever started, so nothing was orphaned")

        let second = try ask([
            .initialize,
            .initialized,
            .call(id: 2, "status", ["id": id]),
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
