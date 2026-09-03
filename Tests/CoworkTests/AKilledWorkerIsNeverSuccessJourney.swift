//: @use-case:dispatch.verdict.a_killed_worker_never_reads_as_success
import CoworkKit
import Foundation
import Testing

/// The journey for `dispatch.verdict.a_killed_worker_never_reads_as_success`.
///
/// The row claims a worker that was killed is reported as killed. The fear
/// behind it is a number read out of context: a wait status carries the signal
/// in one place and the exit code in another, and a reader that takes the
/// wrong byte reports a killed worker as having exited zero — a lie the caller
/// has no way to check.
///
/// Proving it needs a real process because that decoding is the whole risk.
/// Nothing above the kernel can stage a wait status; a run that never happened
/// has no bytes to misread. So the workers here really are stopped by signals,
/// and one of them chooses SIGTERM precisely because its number is 15 — the
/// same 15 another worker here reaches by exiting deliberately. If cowork ever
/// confused the two places that number can live, these two dispatches would
/// come back saying the same thing.
///
/// The worker signals ITSELF rather than being cancelled. A cancellation is
/// cowork's own ending and is written down before anything is signalled, so it
/// would prove the cancellation path and never this one.
@Suite
struct AKilledWorkerIsNeverSuccessJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func ending(of worker: String, named name: String) throws -> String {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "stop abruptly", "backend": name, "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    /// Both the polite signal and the one nothing can catch. A rule that only
    /// held for SIGKILL would leave the ordinary case — an agent CLI killed by
    /// a supervisor — reading as an exit.
    @Test(arguments: [("TERM", 15), ("KILL", 9)])
    func `a worker stopped by a signal is failed, and named as killed`(
        signal: String, number: Int
    ) throws {
        // Printing first, so this is a worker that got somewhere and was then
        // stopped — the case where a hasty reader is most tempted to call the
        // partial work a success.
        let status = try ending(of: """
        printf 'halfway through'
        kill -\(signal) $$
        sleep 5
        """, named: "killed-by-\(signal.lowercased())")

        #expect(status.contains("state: failed"))
        #expect(status.contains("verdict: failed (exit_code_only)"))
        #expect(status.contains("diagnostic: cli.signal"),
                "it was killed, and that is a different fact from exiting badly")
        #expect(status.contains("diagnostic: signal=\(number)"),
                "the number is named as a signal, which is the measurement taken")
        #expect(!status.contains("diagnostic: cli.exit"),
                "nothing here observed an exit code, so nothing may report one")
        #expect(!status.contains("succeeded"))
    }

    @Test func `the same number means different things and is never conflated`() throws {
        // 15 twice: once as the signal that stopped a worker, once as the code
        // a worker chose on its way out. A caller reading only the number would
        // find these identical, which is exactly why the number never travels
        // alone.
        let killed = try ending(of: "kill -TERM $$\nsleep 5", named: "signalled-15")
        let exited = try ending(of: "exit 15", named: "exited-15")

        #expect(killed.contains("diagnostic: signal=15"))
        #expect(exited.contains("diagnostic: exit=15"))
        #expect(!killed.contains("exit=15"), "a kill is not an exit with that code")
        #expect(!exited.contains("signal=15"), "and a chosen code is not a kill")
        // Both failed, so the difference between them is carried by the
        // evidence rather than by the state — which is the point of reporting
        // measurements instead of diagnoses.
        #expect(killed.contains("state: failed"))
        #expect(exited.contains("state: failed"))
    }

    // MARK: The rule is UNCONDITIONAL, and that is separately worth pinning

    /// A note on why this arm exists, because it looks redundant and is not.
    ///
    /// The two arms above drive real signals through the real binary and are
    /// the strong evidence here — they catch the historical defect this row was
    /// written for, which is a wait status decoded at the wrong byte.
    ///
    /// What they cannot reach is the shape of the rule itself. Today a
    /// signalled ending ALWAYS carries a non-zero number, because `ExitStatus`
    /// only ever becomes `.killed(by:)` when the signal bits are set, and both
    /// halves of the evidence are projected from that one value. So a build
    /// that quietly narrowed the rule to "signalled AND non-zero" would behave
    /// identically on every ending the product can currently construct, and
    /// every arm above would stay green.
    ///
    /// That narrowing is worth refusing anyway. The rule is that being killed
    /// OUTRANKS the exit status — not that it usually coincides with a non-zero
    /// one — and the coincidence is a property of one enum today, not a
    /// guarantee. Any new source of ending evidence that does not derive both
    /// halves from the same `ExitStatus` would make the narrowed rule report a
    /// killed worker as a success, which is the one answer this row exists to
    /// forbid. So the rule is pinned where it is decided.
    @Test(arguments: [Int32(0), 9, 15, 143])
    func `a signalled ending is failed whatever number it carries`(status: Int32) throws {
        let verdict = Verdict.of(ProcessEndingEvidence(exitStatus: status,
                                                       terminatedBySignal: true),
                                 declaring: nil)

        #expect(verdict.state == .failed, """
        a worker that was KILLED read as \(verdict.state) because its status was \(status). \
        Being killed outranks the number beside it; a rule that consults the number first \
        reports a stopped worker as having finished.
        """)
        #expect(verdict.diagnostics.contains("cli.signal"), "\(verdict.diagnostics)")
        #expect(!verdict.diagnostics.contains("cli.exit"), """
        nothing here observed an exit code, so nothing may report one: \(verdict.diagnostics)
        """)
    }
}
//: @use-case:end dispatch.verdict.a_killed_worker_never_reads_as_success
