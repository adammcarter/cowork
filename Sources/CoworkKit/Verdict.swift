/// What cowork says a worker's ending meant.
///
/// This is the product. Everything around it carries bytes; this is the rule
/// that decides what they amounted to. It lives in the core rather than inside
/// a backend because it is a decision and not an I/O concern — left inside the
/// process path it could only be checked by performing a run, and no performed
/// run can stage every ending a worker might have.
public struct Verdict: Equatable, Sendable {
    public let state: DispatchState
    /// What was observed, in the caller's hands rather than interpreted for
    /// them. Measurements, never diagnoses (ADR 001 clause 8).
    public let diagnostics: [String]
    /// How much this verdict is worth. A caller is entitled to know that a
    /// `succeeded` came from an exit status alone rather than from a worker
    /// declaring it finished (ADR 001 clause 3).
    public let strength: Strength

    public enum Strength: String, Codable, Equatable, Sendable {
        /// The worker said how it went, in a protocol cowork reads.
        case declared
        /// Only the process's exit status was available. It says the process
        /// ended, not that the work was done.
        case exitCodeOnly = "exit_code_only"
    }

    public init(state: DispatchState, diagnostics: [String] = [], strength: Strength) {
        self.state = state
        self.diagnostics = diagnostics
        self.strength = strength
    }

    /// The weakest honest rule there is: zero succeeded, anything else failed.
    ///
    /// Correct only for a worker that emits no declaration cowork can read,
    /// which is why the verdict carries `exitCodeOnly` — nothing here observed
    /// whether this worker's failures actually do surface as a non-zero exit.
    public static func of(_ run: CompletedRun) -> Verdict {
        of(run, declaring: nil)
    }

    /// The same rule, weighed against whatever the worker declared.
    ///
    /// Separate from the run because a declaration is EVIDENCE OF A DIFFERENT
    /// KIND: the run says how the process ended, the declaration says why the
    /// worker stopped, and only the second can tell a question from a failure.
    public static func of(_ run: CompletedRun, declaring declared: WorkerDeclaration?) -> Verdict {
        // Before the signal rule, because a worker cowork stopped at its
        // ceiling WAS killed by a signal — cowork's own. Letting that rule win
        // would report the mechanism cowork used and hide the reason it used
        // it, so the caller reads "something killed the worker" where the truth
        // is "cowork stopped it because it ran too long" (ADR 019 clause 11).
        if run.reachedDeadline {
            // Both, not one. `deadline` is the cause and belongs first; the
            // signal is still something cowork observed, and dropping an
            // observation to keep the summary tidy is how evidence goes
            // missing (ADR 001 clause 8). A reader who wants to know the
            // worker was killed rather than asked can still see it.
            return Verdict(state: .timedOut,
                           diagnostics: run.terminatedBySignal
                               ? ["deadline", "signal=\(run.exitStatus)"] : ["deadline"],
                           strength: .exitCodeOnly)
        }
        // After the deadline and before the exit rules. After, because a
        // declaration is one claimant among several and never overrides a claim
        // already committed (ADR 026 clause 8) — a worker that declared and then
        // hung past its ceiling was still stopped by cowork, and reporting that
        // as its own tidy question would hide that it wedged. Before, because
        // the whole point is that the worker's own account of why it stopped
        // beats an exit code's guess at it.
        if let declared {
            return Verdict(state: declared.stop == .needsInput ? .needsInput : .blocked,
                           diagnostics: ["declared.\(declared.stop.rawValue)",
                                         "reason=\(declared.reason)"]
                               + (declared.question.map { ["question=\($0)"] } ?? []),
                           strength: .declared)
        }
        if run.terminatedBySignal {
            // `signal=`, not `exit=`: for a killed worker the number IS the
            // signal, and calling it an exit code would report a measurement
            // cowork never took (ADR 001 clause 8).
            return Verdict(state: .failed,
                           diagnostics: ["cli.signal", "signal=\(run.exitStatus)"],
                           strength: .exitCodeOnly)
        }
        if run.exitStatus == 0 {
            return Verdict(state: .succeeded, strength: .exitCodeOnly)
        }
        return Verdict(state: .failed,
                       diagnostics: ["cli.exit", "exit=\(run.exitStatus)"],
                       strength: .exitCodeOnly)
    }
}
