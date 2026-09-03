//: @use-case:dispatch.output.the_run_is_over_before_it_is_reported
import Foundation
import Testing

/// The journey for `dispatch.output.the_run_is_over_before_it_is_reported`.
///
/// The row is about cowork reporting an ending that actually happened rather
/// than one it assumed. Three ways of getting that wrong are named, and each
/// needs a real process to expose: a run reported when the worker STARTED
/// rather than when it finished, a worker killed by a signal dressed up as a
/// clean exit, and a command that never ran at all reported as a run that
/// happened to produce nothing.
///
/// The first is the one no unit test can catch, because "the worker had
/// finished" is only observable as a side effect the worker itself performed
/// out in the world — which is why the worker here writes a file and the
/// journey reads it back rather than trusting cowork's account of the timing.
@Suite
struct TheRunIsOverBeforeItIsReportedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func statusAfterRunning(_ backends: String, on backend: String) throws -> String {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "finish before you are reported", "backend": backend,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: try stage.configured(backends))
        return try #require(replies[3]).text
    }

    @Test func `the worker's own work is done by the time the run is reported`() throws {
        // Written in two halves with a pause between them, so a run reported at
        // the spawn rather than at the ending would read back the opening and
        // not the conclusion. A worker that merely started is not a run that
        // finished.
        let evidence = stage.path("what-the-worker-did")
        let status = try statusAfterRunning(stage.backend("slow", running: try stage.script("slow", """
        printf '%s' 'OPENED' > '\(evidence)'
        sleep 1
        printf '%s' '-AND-CLOSED' >> '\(evidence)'
        """)), on: "slow")

        #expect(status.contains("verdict: succeeded"))
        let performed = (try? String(contentsOfFile: evidence, encoding: .utf8)) ?? "<absent>"
        #expect(performed == "OPENED-AND-CLOSED",
                "the run is reported once the worker has finished, not once it has started")
    }

    @Test func `a worker killed by a signal is never called a clean exit`() throws {
        // The worker kills itself, so the signal is genuinely the worker's own
        // ending rather than something cowork did to it. Nine, because nothing
        // can catch it and turn it into an exit code on the way out.
        let status = try statusAfterRunning(
            stage.backend("suicidal", running: try stage.script("suicidal", """
            echo 'ABOUT-TO-BE-KILLED'
            kill -KILL $$
            """)), on: "suicidal")

        #expect(status.contains("verdict: failed"))
        #expect(status.contains("diagnostic: cli.signal"),
                "the number is a signal, and an exit code is a measurement nobody took")
        #expect(status.contains("diagnostic: signal=9"))
        #expect(!status.contains("verdict: succeeded"))
    }

    @Test func `a command that cannot start fails outright rather than saying nothing`() throws {
        // A launch that never happened has no ending of its own, and reporting
        // it as a run that produced no output would leave the caller unable to
        // tell "the worker said nothing" from "there was never a worker".
        let missing = stage.path("no-such-programme")
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "start something that is not there", "backend": "absent",
                          "workspace": NSNull()]) },
        ], environment: try stage.configured("""
        [cli.absent]
        executable = "\(missing)"
        args = ["{task}"]
        task_delivery = "argv"

        """))

        let answer = try #require(replies[2])
        #expect(answer.isError, "the dispatch failed; it did not quietly succeed with no output")
        #expect(answer.text.hasPrefix("fault: "),
                "cowork could not do its part — the caller's request was not wrong")
        #expect(answer.text.contains("the worker could not be started"))
        #expect(!FileManager.default.fileExists(atPath: missing),
                "and nothing was created at the path to make the launch work")
    }
}
//: @use-case:end dispatch.output.the_run_is_over_before_it_is_reported
