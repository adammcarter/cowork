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
    /// The cause a `timed_out` or `cancelled` ending carries, because those two
    /// words each do two jobs and neither can do its own alone.
    ///
    /// Not optional provenance a caller may ignore: the store's decoder refuses
    /// a record whose state demands one and has none, and refuses one whose
    /// state cannot carry the one it has. `nil` for the four endings that say
    /// everything they mean in a word.
    public let cause: TerminalCause?

    public enum Strength: String, Codable, Equatable, Sendable {
        /// The worker said how it went, in a protocol cowork reads.
        case declared
        /// Only the process's exit status was available. It says the process
        /// ended, not that the work was done.
        case exitCodeOnly = "exit_code_only"
        /// Only the provider's own finish reason was available. It says
        /// generation ended normally, not that the task was done.
        ///
        /// The endpoint's `exitCodeOnly`, and the parallel is precise rather
        /// than convenient:
        ///
        /// ```
        ///   CLI        exitStatus == 0            → succeeded, exit_code_only
        ///   ENDPOINT   finish_reason == "stop"    → succeeded, finish_reason_only
        /// ```
        ///
        /// It is NOT called `protocol_declared`: a finish reason is a
        /// termination fact the provider emitted, not a claim that the task was
        /// done, and a word ending in `declared` would sit beside `declared` —
        /// which means a worker wrote a statement about its own work — and be
        /// read as one.
        ///
        /// Like `exitCodeOnly` it names the CHANNEL and not each individual
        /// fact: a CLI dispatch that hits its ceiling carries `exit_code_only`
        /// though no exit code was read, and an endpoint dispatch that cowork
        /// cancelled or timed out carries this though no finish reason was.
        /// What the ending actually was lives in the diagnostics.
        case finishReasonOnly = "finish_reason_only"
    }

    public init(state: DispatchState, diagnostics: [String] = [], strength: Strength,
                cause: TerminalCause? = nil) {
        self.state = state
        self.diagnostics = diagnostics
        self.strength = strength
        self.cause = cause
    }

    /// The ending a worker's own statement amounts to, weighed against nothing
    /// else.
    ///
    /// Split out because a live session reaches it by a different route: the
    /// statement arrives mid-run, while the worker is still there, and there is
    /// no exit code to weigh it against yet. `needs_input` and `blocked` stay
    /// terminal inside a session and never become aliases for `awaiting_input`
    /// — one says the worker has gone, the other says it is still there.
    ///
    /// It takes a `VerifiedWorkerDeclaration` and nothing looser. The type's
    /// initialiser is unreachable outside the declaration validator, so raw
    /// stdout-shaped JSON — or anything assembled out of retained bytes —
    /// cannot arrive here wearing a statement's clothes.
    ///
    /// **It answers for the two EARLY STOPS only, and `nil` is how that is
    /// enforced rather than remembered.** `succeeded` and `failed` are only
    /// meaningful weighed against how the process actually stopped, and here it
    /// has not — the worker is still there. A session that ended on one of those
    /// claims alone would let a worker close its own conversation by saying it
    /// was finished, which is the ownership ADR 018 clauses 4 and 5 keep with the
    /// station. `nil`, and the loop carries on to the worker's own exit.
    public static func declaring(_ declared: VerifiedWorkerDeclaration) -> Verdict? {
        let state: DispatchState
        switch declared.stop {
        case .needsInput: state = .needsInput
        case .blocked: state = .blocked
        // A switch and not a ternary, which is the point of writing it out: the
        // old `stop == .needsInput ? .needsInput : .blocked` would have compiled
        // unchanged the day the vocabulary grew, and reported every declared
        // success as `blocked`.
        case .succeeded, .failed: return nil
        }
        return Verdict(state: state,
                       diagnostics: declared.diagnostics,
                       strength: .declared)
    }

    /// The weakest honest rule there is: zero succeeded, anything else failed.
    ///
    /// Correct only for a worker that emits no declaration cowork can read,
    /// which is why the verdict carries `exitCodeOnly` — nothing here observed
    /// whether this worker's failures actually do surface as a non-zero exit.
    public static func of(_ ending: ProcessEndingEvidence) -> Verdict {
        of(ending, declaring: Optional<VerifiedWorkerDeclaration>.none)
    }

    /// The ending a stream-json worker's verified final object amounts to,
    /// weighed against how the process stopped.
    ///
    /// **It takes a `VerifiedStreamJSONResult` and nothing looser.** The type's
    /// initialiser is unreachable outside the stream-result parser, so raw
    /// stdout-shaped JSON — or anything assembled out of retained bytes —
    /// cannot arrive here wearing a result's clothes. The firewall is the
    /// shape rather than the body.
    public static func of(_ ending: ProcessEndingEvidence,
                          streamResult result: VerifiedStreamJSONResult?) -> Verdict {
        // Before every stream rule, for the same reason the declaration door
        // does it: a worker that printed a tidy result and then hung past its
        // ceiling was still stopped by cowork, and reporting that as a declared
        // success would hide the hang (ADR 026 clause 8 / ADR 019 clause 11).
        if ending.reachedDeadline {
            return Verdict(state: .timedOut,
                           diagnostics: ending.terminatedBySignal
                               ? ["deadline", "signal=\(ending.exitStatus)"] : ["deadline"],
                           strength: .exitCodeOnly,
                           cause: .timedOut(limit: .total, phase: nil))
        }
        // No verified object is not a success and not a declared failure. The
        // exit code decides the state, the strength stays `exitCodeOnly`, and
        // the absence is NAMED so a caller cannot mistake silence for a clean
        // declaration (ADR 001 clause 7).
        guard let result else {
            let judged = of(ending, declaring: Optional<VerifiedWorkerDeclaration>.none)
            return Verdict(state: judged.state,
                           diagnostics: judged.diagnostics + ["stream.result.absent"],
                           strength: .exitCodeOnly,
                           cause: judged.cause)
        }
        if result.isError {
            // A declared error is a failure even when the process exited zero:
            // the worker said so in a protocol cowork reads, and inventing
            // success over that would be a lie the record then cannot walk back.
            return Verdict(state: .failed, strength: .declared)
        }
        if ending.exitStatus == 0 {
            return Verdict(state: .succeeded, strength: .declared)
        }
        // Declared success cannot hide a nonzero exit. The strength stays
        // `declared` because the object was real; the state is failed because
        // the two witnesses disagree, and the diagnostic names the
        // contradiction rather than picking a winner quietly.
        return Verdict(state: .failed,
                       diagnostics: ["stream.result.contradiction",
                                     "declared.is_error=false",
                                     "exit=\(ending.exitStatus)"],
                       strength: .declared)
    }

    /// The same rule, weighed against whatever the worker declared.
    ///
    /// Separate from the ending because a declaration is EVIDENCE OF A
    /// DIFFERENT KIND: the ending says how the process stopped, the declaration
    /// says why the worker stopped, and only the second can tell a question
    /// from a failure.
    ///
    /// **Neither argument can see a retained byte.** That is the firewall, and
    /// it is the shape rather than the body: a future rule written inside this
    /// function still has nothing here to read output from.
    public static func of(_ ending: ProcessEndingEvidence,
                          declaring declared: VerifiedWorkerDeclaration?) -> Verdict {
        // Before the signal rule, because a worker cowork stopped at its
        // ceiling WAS killed by a signal — cowork's own. Letting that rule win
        // would report the mechanism cowork used and hide the reason it used
        // it, so the caller reads "something killed the worker" where the truth
        // is "cowork stopped it because it ran too long" (ADR 019 clause 11).
        if ending.reachedDeadline {
            // Both, not one. `deadline` is the cause and belongs first; the
            // signal is still something cowork observed, and dropping an
            // observation to keep the summary tidy is how evidence goes
            // missing (ADR 001 clause 8). A reader who wants to know the
            // worker was killed rather than asked can still see it.
            return Verdict(state: .timedOut,
                           diagnostics: ending.terminatedBySignal
                               ? ["deadline", "signal=\(ending.exitStatus)"] : ["deadline"],
                           strength: .exitCodeOnly,
                           // The bound a guardian enforces for itself is the
                           // total ceiling, and naming it is not decoration: a
                           // bare `timed_out` is two facts wearing one word, so
                           // the state cannot be reached without saying which
                           // measured bound was exceeded.
                           cause: .timedOut(limit: .total, phase: nil))
        }
        // After the deadline and before the exit rules. After, because a
        // declaration is one claimant among several and never overrides a claim
        // already committed (ADR 026 clause 8) — a worker that declared and then
        // hung past its ceiling was still stopped by cowork, and reporting that
        // as its own tidy question would hide that it wedged. Before, because
        // the whole point is that the worker's own account of why it stopped
        // beats an exit code's guess at it.
        if let declared {
            // The two early stops beat the exit code outright: only the worker
            // can tell a question from a failure, and that is the whole feature.
            if let stopped = declaring(declared) { return stopped }
            // `succeeded` and `failed` are WEIGHED rather than believed, on
            // exactly the rule `of(_:streamResult:)` already keeps for a
            // declared_result row. A worker that says it finished is a witness,
            // not an authority: cowork settles the ending (ADR 018 clauses 4
            // and 5), and a claim that could overrule the process's own exit
            // would let a worker's last words hide the crash that produced them.
            return weighing(declared, against: ending)
        }
        if ending.terminatedBySignal {
            // `signal=`, not `exit=`: for a killed worker the number IS the
            // signal, and calling it an exit code would report a measurement
            // cowork never took (ADR 001 clause 8).
            return Verdict(state: .failed,
                           diagnostics: ["cli.signal", "signal=\(ending.exitStatus)"],
                           strength: .exitCodeOnly)
        }
        if ending.exitStatus == 0 {
            return Verdict(state: .succeeded, strength: .exitCodeOnly)
        }
        return Verdict(state: .failed,
                       diagnostics: ["cli.exit", "exit=\(ending.exitStatus)"],
                       strength: .exitCodeOnly)
    }

    /// A worker's claim to have finished, weighed against how its process
    /// actually stopped.
    ///
    /// Two witnesses, and where they disagree neither is picked quietly: the
    /// state is the worse of the two and the contradiction is NAMED, so a caller
    /// reading the record can see that the worker said one thing and the shell
    /// said another. The alternative — believing the declaration — would let a
    /// worker report a success over a crash it caused, which is the one lie the
    /// declaration channel must not make possible.
    ///
    /// A declared FAILURE needs no weighing. It agrees with a nonzero exit and
    /// beats a zero one, because a worker saying its own work failed is better
    /// evidence than a shell that exited tidily around it.
//: @use-case:dispatch.lifecycle.a_report_is_a_claim_and_cowork_still_settles
    private static func weighing(_ declared: VerifiedWorkerDeclaration,
                                 against ending: ProcessEndingEvidence) -> Verdict {
        let clean = ending.exitStatus == 0 && !ending.terminatedBySignal
        guard declared.stop == .succeeded else {
            return Verdict(state: .failed, diagnostics: declared.diagnostics,
                           strength: .declared)
        }
        guard clean else {
            return Verdict(state: .failed,
                           diagnostics: declared.diagnostics + ["declare.contradiction"]
                               + [ending.terminatedBySignal
                                   ? "signal=\(ending.exitStatus)"
                                   : "exit=\(ending.exitStatus)"],
                           // The statement was real and cowork read it, so the
                           // strength stays `declared`; what the two witnesses
                           // came to is the state, and the diagnostic says which
                           // disagreed with which.
                           strength: .declared)
        }
        return Verdict(state: .succeeded, diagnostics: declared.diagnostics,
                       strength: .declared)
    }

    // MARK: The narrowing, and exactly what it is worth
    //
    // A whole run still reaches a verdict by these two doors, and they exist
    // for the callers written before the split. What they do NOT do is carry
    // the transcripts any further: each one projects `run.ending` and hands
    // that on, so the bytes stop here and the rule above never receives them.
    //
}
