/// What cowork will tell a caller about one dispatch (ADR 016 clause 2).
///
/// It reports what the record knows and, just as importantly, marks what
/// cowork has not looked at. ADR 001 clause 7: containment nobody established
/// is said out loud as such; output that has not settled is `pending`, not
/// complete. Absent evidence is never filled in with success.
public struct DispatchStatus: Equatable, Sendable {
    public let id: DispatchID
    public let backend: String
    /// The task, exactly as it was given. Here because `list`'s recognition
    /// story depends on it: a list row carries a bounded PREVIEW and sends a
    /// caller here for the exact text — two dispatches sharing a whole preview
    /// and a byte length are told apart nowhere else. A bounded preview is
    /// only an honest answer while the exact text is somewhere a caller can
    /// go for it.
    public let task: String
    /// Where the worker was put before `exec`. Not where it is: cowork's reach
    /// ends at `exec` and the executable may `chdir` immediately after.
    public let workspace: ResolvedWorkspace?
    public let state: DispatchState
    /// How it ended, with the strength of that judgement. `nil` while running.
    public let verdict: Verdict?
    public let containment: Containment
    public let outputSettlement: OutputSettlement
    /// What the worker said. `nil` while it is still saying it.
    public let output: RetainedOutput?
    /// The conversation this dispatch is holding, if it is holding one. `nil`
    /// for every one-shot dispatch, which has no turn to report and must not be
    /// given one.
    public let session: LiveSession?
    /// The standing prose this dispatch was given, and every stage of carrying
    /// it that cowork OBSERVED. `nil` for a dispatch nobody handed any.
    public let standing: StandingEvidence?
    /// What this dispatch froze about continuing. `nil` for a row that declares
    /// no continuation mechanism, which is most of them.
    public let continuation: ContinuationEvidence?

    /// Whether cowork established that the dispatch left nothing running.
    ///
    /// The record's own vocabulary, case for case. Two sets that disagreed
    /// would need a translation, and a value with nowhere to land is a value
    /// answered with the nearest one that fits.
    ///
    /// There is deliberately no `clean`. ADR 022 clause 11 defines it as the
    /// declared discovery mechanisms having run and found no survivor, and this
    /// build has no such discovery — so nothing can earn it, and a case that
    /// can never be earned is one a caller eventually reads off a status and
    /// believes.
    public enum Containment: String, Equatable, Sendable {
        /// Nobody has finished with this dispatch, so the question is still
        /// open. Different from `unchecked`, which says it was closed without
        /// being asked, and a caller waits on one and not the other.
        case pending
        /// Nobody looked, and nobody is going to.
        case unchecked
        /// A worker MAY STILL BE RUNNING. The one value here that asks a caller
        /// to do something about it.
        case fault
    }

    /// Whether everything the worker said has been captured and stored.
    public enum OutputSettlement: String, Equatable, Sendable {
        /// Not finished, or never started. A terminal dispatch does not imply
        /// its output has drained (ADR 018 clause 10).
        case pending
        case complete
        /// Written down and visible to every reader, with the flush that would
        /// prove it survives a power cut left uncompleted. Its own answer
        /// because ADR 018 clause 17 keeps durability and settlement separate:
        /// `complete` vouches for something nothing here can vouch for, and
        /// `fault` throws away an answer that is probably fine.
        case persistenceUncertain = "persistence_uncertain"
        /// The evidence is not coming. Said so a caller stops waiting for it.
        case fault
    }
}

public extension DispatchStatus {
    /// What a caller is told, as lines of `key: value`.
    ///
    /// Here rather than in the transport because it is a set of decisions —
    /// which facts appear, in what order, and how absence is spelt — and a
    /// decision made inside the MCP layer is one no test below the transport
    /// can reach.
    var rendered: String {
        var lines = ["id: \(id.value)",
                     "backend: \(backend)",
                     // The exact text, whole — this is the surface a list
                     // row's bounded preview sends a caller to, and it reads
                     // one record on purpose (ADR 016 clause 2).
                     "task: \(task)",
                     "state: \(state.rawValue)",
                     // Said, not omitted: an absent line reads as a workspace
                     // nobody recorded, and applying no directory action is a
                     // choice somebody made.
                     //
                     // NOT "unconfined". That word describes the worker's
                     // AUTHORITY — that it is loose on the machine by grant —
                     // and cowork established nothing of the kind. What it did
                     // is narrower and duller, and it is all it may say: it
                     // applied no directory-changing action, and whatever the
                     // worker can reach it could reach anyway.
                     "workspace: \(workspace?.path ?? "none applied")"]
        // The conversation, before the ending, because a caller reading a live
        // session is reading it to decide what to say next.
        if let session {
            // Which protocol this worker is speaking, in words a person reads,
            // and then the two facts that make the word checkable: a mutable
            // name alone cannot say which reviewed version was frozen, and the
            // fingerprint is what proves exact compatibility to a process that
            // never held the driver.
            lines.append("session-driver: \(session.driver.identifier)")
            lines.append("session-driver-version: \(session.driver.version)")
            lines.append("session-driver-fingerprint: \(session.driver.fingerprint)")
            lines.append("current-turn: \(session.currentTurn)")
            if let last = session.lastSuccessfulTurn {
                lines.append("last-successful-turn: \(last)")
            }
            if let transfer = session.inputTransfer {
                lines.append("input-transfer: \(transfer.rawValue)")
            }
            // The turn a caller must NAME to answer this session, and only
            // while there is one to answer. There is no absent, zero, wildcard
            // or latest shortcut, so a caller reads the number here and hands
            // exactly it back.
            if state == .awaitingInput {
                lines.append("awaiting-reply-to-turn: \(session.currentTurn)")
            }
        }
        if let verdict {
            lines.append("verdict: \(verdict.state.rawValue) (\(verdict.strength.rawValue))")
            // The cause the word cannot carry alone. Rendered as its own lines
            // rather than folded into the verdict, because a caller branches on
            // them: `timed_out` does not mean the worker computed too long, and
            // `cancelled` has never meant only that somebody asked.
            switch verdict.cause {
            case let .timedOut(limit, phase):
                lines.append("timeout-limit: \(limit.rawValue)")
                if let phase { lines.append("timeout-phase: \(phase.rawValue)") }
            case let .cancelled(cause):
                lines.append("cancellation-cause: \(cause.rawValue)")
            case .none:
                break
            }
            // One diagnostic per line: they are separate observations, and
            // joining them loses where one ends and the next begins.
            lines += verdict.diagnostics.map { "diagnostic: \($0)" }
        }
        // What cowork DID about the caller's standing prose, and never what the
        // worker read. Round 1 finding 3: the record carries the stages cowork
        // actually observed and stops there, so `delivered` and `received` stay
        // reserved for a proof it holds — and it holds none for a CLI worker.
        if let standing {
            // The size beside the fact, rather than a bare token and a separate
            // count. It is what lets a later reader tell rules that were in
            // force apart from a caller whose prose was quietly dropped.
            lines.append("standing.requested=\(standing.requestedBytes)")
            // The path too, because it is the one thing that makes the claim
            // checkable: a reader can go and see whether the prose is still
            // there, and against what the worker was launched with.
            if let claim = standing.claim {
                lines.append("standing.written=\(claim.path)")
            }
            switch standing.carriage {
            case .argv:
                lines.append("standing.offered=argv")
                // ALWAYS, for the CLI carrier. Cowork cannot see a file being
                // opened, and prose an agent never read looks exactly like
                // prose that did not help.
                lines.append("standing.load=unverified")
            case .request:
                // A DIFFERENT claim rather than a stronger one: it is about the
                // request cowork sent, so it borrows neither the CLI carrier's
                // word nor its uncertainty.
                lines.append("endpoint.standing-in-request")
            case .none:
                break
            }
            if let cleanup = standing.cleanup {
                lines.append("standing.cleanup=\(cleanup.rawValue)")
            }
        }
        // Also said out loud: "nobody looked" is not nothing (ADR 001 clause 7).
        lines.append("containment: \(containment.rawValue)")
        lines.append("output: \(outputSettlement.rawValue)")
        lines += continuationLines

        // The prose itself, retained with the dispatch (ADR 025 clause 10) so a
        // later reader can see what constraints the work was done under.
        //
        // In a labelled block like the two channels below, and for the same
        // reason: it is somebody else's multi-line text, and folded onto a
        // `key: value` line it would be a value that can forge fields.
        if let standing {
            lines.append("--- standing ---")
            lines.append(standing.prose)
        }
        if let output {
            // Loss before content, so a reader cannot take the tail for the
            // whole answer without having been told (ADR 020 clause 5).
            if !output.isComplete {
                lines.append("output-dropped-bytes: "
                    + "\(output.standardOutput.droppedBytes + output.standardError.droppedBytes)")
            }
            if !output.standardOutput.isValidText || !output.standardError.isValidText {
                lines.append("output-not-text: characters were replaced to render this")
            }
            // Labelled and kept apart, because which channel said a thing is
            // part of what it means (ADR 020 clause 2).
            if !output.standardOutput.text.isEmpty {
                lines.append("--- stdout ---")
                lines.append(output.standardOutput.text)
            }
            if !output.standardError.text.isEmpty {
                lines.append("--- stderr ---")
                lines.append(output.standardError.text)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Everything this dispatch has to say about continuing, in the order a
    /// reader meets it: what it was built from, what was approved to build it,
    /// what came back, what that established, and what it left behind.
    ///
    /// **The pointer and the verdict are different fields and only the second
    /// ever carries a claim.** `attempt-of` is written the moment a follow-up is
    /// admitted, long before anything is witnessed, so it never says
    /// `continued` — and nothing here derives one from the other. A reader that
    /// wants to say a conversation carried on has to look at the thing that was
    /// actually established.
    ///
    /// Every line is DERIVED, none is stored: the handle is read out of the
    /// transcript that already settled, and the verdict from comparing it with
    /// what was sent. A record that could be amended after its ending to say it
    /// continued would be an ending revised by evidence (ADR 018 clause 5).
    private var continuationLines: [String] {
        guard let continuation else { return [] }
        var lines: [String] = []
        // The handle that came back to THIS dispatch, whoever it was for.
        let returned = ContinuationHandle.read(continuation.field, from: output)

        if let attempt = continuation.attempt {
            lines.append("attempt-of: \(attempt.predecessor)")
            // The whole acknowledgement, so a later reader sees WHICH transition
            // was approved rather than merely that something was.
            if let acknowledged = attempt.acknowledged {
                lines.append("predecessor-fingerprint: \(acknowledged.predecessorFingerprint)")
                lines.append("current-fingerprint: \(acknowledged.currentFingerprint)")
            }
            lines.append("continuation-handle-sent: \(attempt.handleSent)")
            // "A different handle came back" and "no handle came back at all"
            // are different facts and a caller acts differently on them, so the
            // absence is SAID rather than left out.
            lines.append("continuation-handle-returned: \(returned ?? "none")")
            if let verdict = continuation.verdict(handleReturned: returned) {
                lines.append("continuation: \(verdict.rawValue)")
            }
        }
        // What this dispatch itself issued, for a successor to use — and whether
        // that handle may ever be witnessed. Beside each other because the
        // second is about the first: a run that issued nothing has neither, and
        // a witness marker over an absent handle would describe nothing.
        if let returned {
            lines.append("continuation-handle: \(returned)")
            lines.append("continuation-witness: \(continuation.witness.rawValue)")
        }
        return lines
    }
}

/// Reading a dispatch back. Read-only by construction: it holds a store and
/// asks it questions, and has no way to change anything (ADR 016 clause 7).
public struct Status: Sendable {
    /// The caller named something that does not exist. Distinct from a fault,
    /// which is cowork failing to answer a fair question.
    public enum Refused: Error, Equatable, Sendable {
        case noSuchDispatch(DispatchID)
    }

    private let records: DispatchRecords

    public init(records: DispatchRecords) {
        self.records = records
    }

    /// Reading back an identifier a caller was given.
    ///
    /// Takes the string rather than a `DispatchID`, because minting one stays
    /// cowork's alone (ADR 016 clause 3) — a caller hands back what it was
    /// told, and a value naming nothing is refused rather than trusted.
    public func of(_ value: String) throws -> DispatchStatus {
        try of(DispatchID(value: value))
    }

    public func of(_ id: DispatchID) throws -> DispatchStatus {
        guard let record = try records.record(id) else {
            throw Refused.noSuchDispatch(id)
        }
        return DispatchStatus(
            id: record.id,
            backend: record.backend,
            task: record.task,
            workspace: record.workspace,
            state: record.state,
            verdict: record.verdict,
            // Both read from the record. Both used to be answered around it —
            // containment from a constant, settlement from whether an output
            // happened to be there — which was defensible only while nothing
            // wrote either field. The guardian has recorded reap failures since,
            // so a worker that may have survived had its `fault` stop at the
            // store instead of reaching the one caller who could act on it; and
            // an ending settled with nothing to give was reported as one whose
            // transcript was still coming, which it never was.
            containment: DispatchStatus.Containment(record.containment),
            outputSettlement: DispatchStatus.OutputSettlement(record.settlement),
            output: record.output,
            session: record.session,
            standing: record.standing,
            continuation: record.continuation)
    }
}

private extension DispatchStatus.Containment {
    /// Switched rather than carried across by raw value, so a case added to the
    /// record's vocabulary stops the build here and is decided about, instead of
    /// arriving at a caller as whatever this fell back to.
    init(_ recorded: CoworkKit.Containment) {
        switch recorded {
        case .pending: self = .pending
        case .unchecked: self = .unchecked
        case .fault: self = .fault
        }
    }
}

private extension DispatchStatus.OutputSettlement {
    /// See the note on `DispatchStatus.Containment`'s. A settlement that could
    /// not be written becomes `fault` rather than anything a caller might wait
    /// on, because waiting is the one thing that never ends there.
    init(_ recorded: Settlement) {
        switch recorded {
        case .pending: self = .pending
        case .complete: self = .complete
        case .persistenceUncertain: self = .persistenceUncertain
        case .persistenceFault: self = .fault
        }
    }
}
