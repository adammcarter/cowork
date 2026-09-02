@testable import CoworkKit
import Foundation
import Testing

/// The window between being asked to stop and being made to (ADR 022 clause 6).
///
/// **Written because a mutation survived.** `ExecutionBound`'s default grace was
/// changed from two seconds to ZERO and every test in the repository stayed
/// green — including `GuardianRunTests/asks a worker to stop before making it`,
/// which exists for this exact rule.
///
/// It survived because that test's worker answers the instant `SIGTERM` lands:
///
/// ```
///   trap 'echo stopping-cleanly; exit 0' TERM
/// ```
///
/// With a zero grace the escalation is TERM then KILL back to back, and the
/// shell's trap wins that race often enough to keep the assertion green. So the
/// test reads as a guard on the grace and is really a guard on the SIGNAL — the
/// window it appears to defend can be deleted without it noticing.
///
/// Two things make that unguarded window matter rather than being pedantry:
///
/// ```
///   every production bound uses the DEFAULT grace
///     Configuration            ExecutionBound(total:) — grace never passed
///     ExecutionBound.unbounded  the same
///   no test anywhere passes an explicit grace
/// ```
///
/// So the number these tests pin is the number every worker on the machine
/// actually gets.
@Suite
struct TheGraceIsLongEnoughToBeUsedTests {

    /// Copied rather than shared: `GuardianRunTests` keeps its own private one,
    /// and a worker left behind by an aborted run is this suite's mess to clear
    /// whether or not that suite is compiled beside it. The marker is a minted
    /// UUID, so this can only ever match this test's own fixture.
    private func removeSurvivors(matching marker: String) {
        let killing = Process()
        killing.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killing.arguments = ["-9", "-f", marker]
        try? killing.run()
        killing.waitUntilExit()
    }

    @Test func `the grace nobody names is the one ADR 022 clause 6 requires`() {
        // A constant, pinned deliberately. Every dispatch cowork runs takes this
        // value — `Configuration` builds its bound from `total` alone — so the
        // default is not a convenience, it is the shipped behaviour, and a
        // change to it is a decision rather than a tidy-up.
        #expect(ExecutionBound(total: .seconds(60)).grace == .seconds(2),
                "a worker gets two seconds between being asked to stop and being made to")
        #expect(ExecutionBound.unbounded.grace == .seconds(2), """
        the bound a dispatch gets when nothing said otherwise has lost its grace. A worker with \
        no TIME ceiling still gets a stopping window — the two are different things, and \
        removing the ceiling must not take the politeness with it.
        """)
    }

    @Test(.timeLimit(.minutes(1)))
    func `a worker that needs a moment to stop cleanly still gets to`() async throws {
        // The behavioural half, written so LUCK CANNOT PASS IT. The worker
        // deliberately takes a beat before answering, so a grace of zero kills
        // it mid-sleep and the transcript loses the word. The existing test's
        // worker replies instantly and wins the race against its own SIGKILL,
        // which is why it could not see the window disappear.
        //
        // 300ms is chosen to sit well inside a two-second grace and well outside
        // any plausible signal-delivery race — the failure this must not have is
        // a FALSE red on a loaded machine, which would be worse than the gap it
        // closes.
        let marker = "cowork-grace-window-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }

        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c",
                                   "trap 'sleep 0.3; echo stopped-after-thinking; exit 0' TERM; "
                                       + "echo working; sleep 120 & wait",
                                   marker]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline, "the ceiling is what asked it to stop")
        #expect(run.standardOutput.text.contains("stopped-after-thinking"), """
        a worker that needed a third of a second to shut down cleanly was killed before it \
        could. The grace exists so a worker can flush a partial answer and stop the children \
        it started; a window too small to use is the same as no window. \
        Got: \(run.standardOutput.text.prefix(300))
        """)
    }
}
