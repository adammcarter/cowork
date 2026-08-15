@testable import CoworkKit
import Foundation
import Testing

/// The one place a run becomes evidence, and every fact that must survive it.
///
/// **Written because a mutation survived, and this is the worst of the three.**
/// `CompletedRun.ending` — the projection `Registry` uses on the real path
/// (`Registry.swift:1945`) — was changed to hardcode `reachedDeadline: false`
/// and all 2,892 tests stayed green.
///
/// What that costs a caller:
///
/// ```
///   a worker cowork killed at its ceiling
///     truthfully     state: timed_out    your work ran out of time
///     with the bug   state: failed       your work broke
/// ```
///
/// The whole reason `reachedDeadline` is a separate field from
/// `terminatedBySignal` — said in `CompletedRun`'s own comment — is that "a
/// worker killed by something else is not a timeout, and a report that
/// conflated them would name the wrong cause". The projection could silently
/// drop it and nothing noticed.
///
/// It survived because the suites that care about timing out construct
/// `ProcessEndingEvidence` DIRECTLY — `VerdictTests` passes one in, and
/// `GuardianPhaseTests` builds its own. Both are downstream of the projection,
/// so both are blind to it. Every test of the rule looked one step past where
/// the rule lives.
///
/// So this suite tests the PROJECTION, at the boundary, and asserts the fact
/// end to end rather than field by field: a run that reached its deadline must
/// still be judged `timed_out` after being narrowed.
@Suite
struct TheEndingProjectionCarriesEveryFactTests {

    private func run(exitStatus: Int32 = 9,
                     terminatedBySignal: Bool = true,
                     reachedDeadline: Bool = false) -> CompletedRun {
        CompletedRun(exitStatus: exitStatus,
                     standardOutput: Transcript(text: "working"),
                     terminatedBySignal: terminatedBySignal,
                     reachedDeadline: reachedDeadline)
    }

    @Test func `a run that reached its deadline still says so once narrowed`() {
        let ending = run(reachedDeadline: true).ending

        #expect(ending.reachedDeadline, """
        the projection dropped the deadline fact. Everything downstream judges from this \
        value, so a worker cowork stopped at its ceiling would be reported as one that \
        merely broke — and the caller loses the difference between "out of time" and \
        "went wrong".
        """)
    }

    @Test func `the narrowed evidence is still judged a timeout`() {
        // The consequence, not the field. A projection that kept the flag but
        // moved it somewhere the verdict does not read would pass the test
        // above and fail this one.
        let verdict = Verdict.of(run(reachedDeadline: true).ending)

        #expect(verdict.state == .timedOut, """
        a run that reached its deadline was judged \(verdict.state) after the projection. \
        `timed_out` and `failed` are different answers to "why did this stop", and the \
        ceiling is cowork's own doing rather than the worker's.
        """)
    }

    @Test func `a run that ended on its own account is not called a timeout`() {
        // The other direction, so the tests above cannot be satisfied by a
        // projection that hardcodes `true`.
        let verdict = Verdict.of(run(exitStatus: 1, terminatedBySignal: false).ending)

        #expect(!run(exitStatus: 1, terminatedBySignal: false).ending.reachedDeadline,
                "no deadline was reached, and none is invented")
        #expect(verdict.state == .failed,
                "a worker that failed on its own is failed, not timed out")
    }

    @Test func `every other ending fact survives the narrowing too`() {
        // The projection exists to throw the TRANSCRIPTS away and nothing else.
        // Pinned as one assertion per fact so a future edit that drops a
        // different field is caught by name rather than by a downstream
        // surprise.
        let ending = run(exitStatus: 42, terminatedBySignal: true,
                         reachedDeadline: true).ending

        #expect(ending.exitStatus == 42, "the status the child reported")
        #expect(ending.terminatedBySignal, "that it was killed rather than exiting")
        #expect(ending.reachedDeadline, "and that cowork's own ceiling is why")
    }
}
