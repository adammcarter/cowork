//: @use-case:dispatch.output.a_grandchild_holding_the_pipe_does_not_strand_the_run
import Foundation
import Testing

/// The journey for `dispatch.output.a_grandchild_holding_the_pipe_does_not_strand_the_run`.
///
/// The scar: a reader that waits for end-of-file waits for the LAST holder of
/// the write end, not for the worker. An agent CLI's own helper routinely
/// outlives it, so a run could be over and its answer sitting in the pipe while
/// cowork went on listening for an end nobody was going to send.
///
/// Proving that needs a helper that genuinely survives the worker, which means
/// it must escape the process group cowork kills — otherwise the SIGKILL that
/// ends the run closes the pipe and the journey passes for the wrong reason.
/// `set -m` is what does it: with job control on, a background job leads its
/// own group, so the helper is still there holding the pipe when the run is
/// reported. The journey checks that it was, because a helper that had already
/// gone would prove nothing at all.
@Suite
struct AGrandchildHoldingThePipeJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `the run ends with its worker, not with the helper that outlived it`() throws {
        let survivors = stage.path("helpers")
        // Long enough that a run waiting for this helper's end-of-file is
        // unmistakably a run that stranded, rather than one that was merely
        // slow.
        let worker = try stage.script("leaky", """
        set -m
        sleep 30 &
        echo $! > '\(survivors)'
        echo 'THE-ANSWER-BEFORE-I-LEFT'
        """)

        let started = Date()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "leave a helper behind", "backend": "leaky",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: try stage.configured(stage.backend("leaky", running: worker)))
        let took = Date().timeIntervalSince(started)

        let helpers = processesRecorded(in: survivors)
        defer { for pid in helpers { kill(pid, SIGKILL) } }

        let status = try #require(replies[3]).text
        // Both halves, because an empty list satisfies "all of them survived"
        // and would pass this journey without a helper ever having existed.
        #expect(!helpers.isEmpty, "the worker never recorded a helper")
        #expect(helpers.allSatisfy(stillRunning),
                "the helper had already gone, so nothing was holding the pipe open")
        #expect(took < 15, "the run returned when the worker exited, not when the helper did")
        #expect(status.contains("verdict: succeeded"))
        #expect(spokenOnStdout(status).contains("THE-ANSWER-BEFORE-I-LEFT"),
                "and what the worker said before exiting is still captured")
    }
}
//: @use-case:end dispatch.output.a_grandchild_holding_the_pipe_does_not_strand_the_run
