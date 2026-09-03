//: @use-case:dispatch.lifecycle.a_worker_that_never_finishes_is_ended_rather_than_waited_on
import Foundation
import Testing

/// The journey for `dispatch.lifecycle.a_worker_that_never_finishes_is_ended_rather_than_waited_on`.
///
/// The row claims a worker that will not finish is ENDED rather than waited
/// out, and that the ending says what it is: `timed_out` because cowork stopped
/// it at its ceiling, not `failed`, which is the work's own doing and is
/// answered differently. It also claims the run's remains survive the stop —
/// what the worker managed to say is kept, and nothing it started is left
/// behind.
///
/// A ceiling has nothing to bound unless something genuinely refuses to end, so
/// every claim here needs a real process that really does not exit. A stub
/// returning `timed_out` on request would prove the word and none of the
/// behaviour.
@Suite
struct ExecutionCeilingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a worker that never exits is stopped at its ceiling and reported as a deadline`()
        throws
    {
        let pids = stage.path("pids")
        let wedged = try stage.script("wedged", """
        printf '%s\\n' "$$" > '\(pids)'
        sleep 600 &
        printf '%s\\n' "$!" >> '\(pids)'
        printf 'got this far and no further'
        wait
        """)
        let environment = try stage.configured(
            stage.backend("wedged", running: wedged, ceilingSeconds: 2))

        let started = Date()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "something that will never come back", "backend": "wedged",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 40]) },
        ], environment: environment)

        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed < 30, "the ceiling ended it rather than the worker's own ten minutes")

        let status = try #require(replies[3]).text
        #expect(status.contains("state: timed_out"),
                "cowork's doing, and a caller answers that differently from work that broke")
        #expect(status.contains("diagnostic: deadline"),
                "it names the measurement that was exceeded")
        #expect(!status.lowercased().contains("sigkill") && !status.lowercased().contains("signal"),
                "and never reports the signal cowork itself used to stop the worker")
        #expect(spokenOnStdout(status).contains("got this far and no further"),
                "what arrived before the ceiling is kept, not thrown away with the run")

        let running = processesRecorded(in: pids)
        #expect(running.count == 2, "the worker and the child it started")
        #expect(allGone(running),
                "a ceiling that left a grandchild running would have bounded nothing")
    }

    @Test func `a worker that finishes inside a generous ceiling keeps its own ending`() throws {
        // The other half, and the one that stops the first from being satisfied
        // by a ceiling that fires on everything. A deadline that had nothing to
        // do with this run must not colour it.
        let environment = try stage.configured(
            stage.backend("prompt", running: try stage.script("prompt", "printf 'well within it'"),
                          ceilingSeconds: 120))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "be quick about it", "backend": "prompt",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        let status = try #require(replies[3]).text
        #expect(status.contains("state: succeeded"))
        #expect(!status.contains("deadline"))
    }
}
//: @use-case:end dispatch.lifecycle.a_worker_that_never_finishes_is_ended_rather_than_waited_on
