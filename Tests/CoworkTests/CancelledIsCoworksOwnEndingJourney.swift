import Foundation
import Testing

/// The journey for `dispatch.lifecycle.a_caller_can_stop_a_dispatch_and_reads_back_coworks_own_ending`.
///
/// The row claims a caller can stop live work and is told plainly that COWORK
/// stopped it — `cancelled`, never the `failed` that cowork's own signal would
/// otherwise produce — and that stopping it neither loses what the worker had
/// already said nor leaves anything of it running.
///
/// None of that can be shown without a real process. A stub has no exit status
/// for a signal to overwrite, nothing in a pipe to lose, and no children to
/// leave behind — so an implementation that published the kill's own exit, or
/// dropped the transcript, or missed the worker's own child, would pass every
/// test that did not spawn one.
@Suite
struct CancelledIsCoworksOwnEndingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that says something, starts a child of its own, and then would
    /// go on for five minutes. The child matters: a cancellation that killed
    /// only the process cowork spawned would leave it behind, and the row's
    /// claim is about everything the run started.
    private func longRunningWorker(recordingPidsIn pids: String) throws -> String {
        try stage.script("long", """
        printf '%s\\n' "$$" > '\(pids)'
        sleep 300 &
        printf '%s\\n' "$!" >> '\(pids)'
        printf 'starting the long job'
        wait
        """)
    }

    @Test func `a stopped dispatch ends cancelled, keeps what was said, and leaves nothing running`()
        throws
    {
        let pids = stage.path("pids")
        let environment = try stage.configured(
            stage.backend("long", running: try longRunningWorker(recordingPidsIn: pids)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "a job nobody wants finished", "backend": "long",
                          "workspace": NSNull()]) },
            { replies in
                // The step blocks until the worker has written its processes
                // down. Cancelling before that would be cancelling a dispatch
                // in its launch window — a real behaviour, and a different row
                // — and this one is about stopping a worker that is genuinely
                // going.
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let stopped = try #require(replies[3])
        #expect(!stopped.isError, "the caller asked for it to be stopped and it was stopped")
        #expect(stopped.text.contains("state: cancelled"),
                "never `failed`: cowork killed this, and the two are answered differently")
        #expect(stopped.text.contains("diagnostic: cancelled.requested"),
                "somebody asked — not a shutdown, a ceiling, or a lost owner")
        #expect(spokenOnStdout(stopped.text).contains("starting the long job"),
                "the part of the answer that had arrived is still there")

        let started = processesRecorded(in: pids)
        #expect(started.count == 2, "the worker and the child it started")
        #expect(allGone(started), "nothing the run started is still going")
    }

    @Test func `stopping a dispatch that already ended returns the ending that stood`() throws {
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "printf 'done'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "a job that finishes first", "backend": "quick",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_cancel", ["id": identifier(replies[2])]) },
        ], environment: environment)

        let afterwards = try #require(replies[4])
        #expect(!afterwards.isError, "asking for a finished dispatch to stop is not a mistake")
        #expect(afterwards.text.contains("state: succeeded"),
                "the first ending is the ending; a late cancellation does not overwrite it")
        #expect(!afterwards.text.contains("cancelled"))
    }

    @Test func `an identifier nobody issued is refused rather than answered`() throws {
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "printf 'done'")))

        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_cancel", ["id": "d_nobody-issued-this"])],
                              environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("no such dispatch: d_nobody-issued-this"),
                "refused by name, never answered as though something had been stopped")
    }
}
