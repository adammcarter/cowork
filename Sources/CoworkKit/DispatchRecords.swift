/// Where accepted dispatches are written down.
///
/// `write` returns only once the record is installed: the dispatcher publishes
/// an identifier on the strength of that, so a store that cannot install it
/// must throw rather than return (ADR 016 clause 10, ADR 021).
///
/// Every mutation answers with the `Durability` it achieved, because installed
/// and durable are different facts and the caller decides differently on each
/// (ADR 018 clause 17). A store that could only throw or succeed would force
/// every caller to treat a visible-but-unproven record as either a failure or a
/// promise, and it is neither.
///
/// `settle` is at-most-once. The first ending to commit is the dispatch's
/// ending; every later claim is refused with the ending that already stood,
/// never applied over it (ADR 018 clause 5).
///
/// The owner-carrying and settlement forms are requirements rather than
/// conveniences on one store, because callers hold this protocol rather than a
/// concrete type. An extension method would bind at compile time and quietly
/// drop the epoch on the way to a store that does keep it, which is the exact
/// silence ADR 018 clause 15 cannot afford.
public protocol DispatchRecords: Sendable {
    @discardableResult
    func write(_ record: DispatchRecord) throws -> Durability
    /// The same write, naming the epoch answerable for the record
    /// (ADR 018 clause 15).
    @discardableResult
    func write(_ record: DispatchRecord, owner: Epoch?) throws -> Durability
    /// The task has been handed over: `queued` becomes `running`. Separate from
    /// `write` because the two mark different moments — one that a dispatch
    /// exists, one that a worker has it — and a crash between them is a
    /// different situation with a different safe response.
    @discardableResult
    func start(_ id: DispatchID) throws -> Durability
    /// The same hand-over, naming the epoch answerable for the record.
    @discardableResult
    func start(_ id: DispatchID, owner: Epoch?) throws -> Durability
    /// A launch has been authorised: `queued` becomes `launching`
    /// (ADR 018 clause 14). Installed BEFORE anything is spawned, because the
    /// two orderings without it both lie — persist `running` first and status
    /// reports a worker that does not exist, persist it after and status
    /// reports `queued` while a process already holds the task.
    ///
    /// Refused by name for a record that has already ended, so an authorisation
    /// racing a committed cancellation learns which ending won rather than
    /// being told only that nothing was installed.
    @discardableResult
    func launching(_ id: DispatchID, owner: Epoch?) throws -> Durability
    /// The spawn that authorisation permitted has been registered:
    /// `launching` becomes `running`.
    ///
    /// Separate from `start` because it closes a window `start` never opens.
    /// `start` hands the task to a worker from `queued`; this one ends the
    /// launch uncertainty, and it must be able to report an ending that
    /// committed while the guardian was inside the spawn syscall — which
    /// `start`, answering a second hand-over with "nothing was installed",
    /// cannot say.
    @discardableResult
    func spawned(_ id: DispatchID, owner: Epoch?) throws -> Durability
    /// Write down which worker this record is answerable for, and the absolute
    /// second its ceiling passes.
    ///
    /// On the PROTOCOL rather than on the durable store alone, so a registry
    /// holding either one writes the fact through the same door. The in-memory
    /// store keeps it faithfully even though nothing will ever read it back
    /// across a process — a store that silently dropped it would make every test
    /// over the in-memory one prove less than it appears to.
    ///
    /// Only a DETACHED run ever calls this. An attached worker's identity lives
    /// on the guardian holding it, in the process that owns the record, which
    /// outlives neither and needs no file.
    @discardableResult
    func noteWorker(_ id: DispatchID, _ worker: RecordedWorker?, deadline: Int?,
                    declarationToken: String?, owner: Epoch?) throws -> Durability
    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?) throws -> Durability
    /// The same ending, naming the epoch answerable for the record.
    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?,
                owner: Epoch?) throws -> Durability
    /// The evidence that arrives after the ending has already been committed.
    ///
    /// `expecting` is the generation the caller last saw, so a claimant holding
    /// a pre-ending snapshot is told it is stale rather than allowed to write
    /// over the settlement that replaced it.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?) throws -> Durability
    /// The same settlement, carrying usage evidence the transport observed.
    ///
    /// Its own requirement rather than a field folded only into one store, so a
    /// caller holding this protocol cannot drop the observation on the way to a
    /// store that keeps it. `nil` means no observation was recorded — which is
    /// distinct from an observed `not_reported` result.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?) throws -> Durability
    /// The same settlement, carrying the continuation handle the capture read
    /// off the worker's stdout while it was still running.
    ///
    /// Its own requirement on the `usage` pattern and for its reason: callers
    /// hold this protocol, so an extension method would bind at compile time and
    /// quietly drop the handle on the way to a store that does keep it — and a
    /// dropped handle is a conversation nobody can continue, which is the exact
    /// defect this capture exists to fix. `nil` means nothing was captured,
    /// which for a row with no continuation mechanism is every dispatch.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?,
                        continuationHandle: String?) throws -> Durability
    /// The same settlement, carrying what the worker REPORTED PRODUCING in the
    /// statement it wrote through the declaration channel.
    ///
    /// Its own requirement on the `continuationHandle` pattern and for its
    /// reason: callers hold this protocol, so an extension method would bind at
    /// compile time and quietly drop the list on the way to a store that does
    /// keep it. Empty is every dispatch whose worker reported nothing, which is
    /// most of them.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?,
                        continuationHandle: String?,
                        deliverables: [WorkerDeclaration.Deliverable]) throws -> Durability
    /// Write down that the evidence for an ending that already stands could not
    /// be kept.
    ///
    /// Its own call rather than a flag on `settleEvidence`, because the two say
    /// opposite things: one hands over what the worker said, the other admits
    /// that nobody will. A waiter resumes on the fault instead of hanging on a
    /// record that will never settle (ADR 018 clause 17).
    @discardableResult
    func failSettlement(_ id: DispatchID, expecting generation: Generation,
                        because reason: String, owner: Epoch?) throws -> Durability
    /// Write down where this dispatch's capture ended up, without touching
    /// anything else the record says.
    ///
    /// A requirement rather than a convenience for the reason the
    /// owner-carrying forms are: callers hold this protocol, and an extension
    /// method would bind at compile time and quietly drop the capture on the
    /// way to a store that does keep it.
    @discardableResult
    func settleCapture(_ id: DispatchID, _ capture: CaptureState,
                       owner: Epoch?) throws -> Durability
    /// Write down what cowork did about this dispatch's standing prose, without
    /// touching anything else the record says.
    ///
    /// A requirement rather than a convenience on one store, for the reason the
    /// owner-carrying forms are: callers hold this protocol, and an extension
    /// method would bind at compile time and quietly drop the evidence on the
    /// way to a store that does keep it.
    @discardableResult
    func noteStanding(_ id: DispatchID, _ standing: StandingEvidence,
                      owner: Epoch?) throws -> Durability
    /// Change the live facts of a record — the conversation it is holding —
    /// under that record's own lock, deciding from the bytes that read there.
    ///
    /// A requirement rather than a convenience on one store, for the reason the
    /// owner-carrying forms are: callers hold this protocol, and an extension
    /// method would bind at compile time and quietly drop the decision on the
    /// way to a store that does keep it.
    ///
    /// `decide` answers `nil` for a record that needs nothing, and then nothing
    /// is installed — which is what lets a poll ASK under the lock without
    /// paying a durable write every time the answer is no.
    @discardableResult
    func amending(_ id: DispatchID, owner: Epoch?,
                  _ decide: (DispatchRecord) throws -> DispatchRecord?) throws -> Durability
    /// Write down what HAPPENED about this dispatch's teardown, without
    /// touching anything else the record says (ADR 027 clause 8).
    ///
    /// On the `settleCapture` pattern and for its reason: a TERMINAL record is
    /// exactly what this is for — teardown only ever runs after the ending and
    /// its evidence have committed — and the install goes through a transition
    /// that structurally cannot reach the verdict, containment or settlement
    /// fields.
    @discardableResult
    func noteTeardown(_ id: DispatchID, _ fact: TeardownFact,
                      owner: Epoch?) throws -> Durability
    func record(_ id: DispatchID) throws -> DispatchRecord?
}

public extension DispatchRecords {
    /// A store that does not record a worker SAYS SO, rather than appearing to.
    ///
    /// The default exists so the two real stores carry the fact and a test
    /// double that will never be asked for it stays a few lines long — but it
    /// refuses rather than succeeding quietly, because the one thing a caller
    /// must never be told is that a worker was written down when it was not. A
    /// record that claims a detached worker and names none is a record nobody
    /// can ever settle.
    @discardableResult
    func noteWorker(_ id: DispatchID, _ worker: RecordedWorker?, deadline: Int?,
                    declarationToken: String?, owner: Epoch?) throws -> Durability {
        .notCommitted("this store does not record which worker a dispatch is answerable for")
    }


    /// Settling an ending with nothing retained — a dispatch that produced no
    /// output cowork could keep, or a caller that only cares about the ending.
    /// Kept so "there was no output" stays sayable without inventing an empty
    /// transcript that claims the worker said nothing.
    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict) throws -> Durability {
        try settle(id, as: verdict, with: nil)
    }

    /// A store with no notion of ownership records the write and nothing about
    /// who is answerable for it.
    ///
    /// Safe only because ownership exists to stop one process settling
    /// another's live work across a restart, and a store that dies with its
    /// process has no such records to protect: `Ownership` reconciles the
    /// filesystem store by name and can never reach these. Left unwritten
    /// rather than filled in, because an owner nobody granted is reconcilable
    /// by whoever guesses the epoch.
    @discardableResult
    func write(_ record: DispatchRecord, owner: Epoch?) throws -> Durability {
        try write(record)
    }

    /// See `write(_:owner:)`.
    @discardableResult
    func start(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try start(id)
    }

    /// See `write(_:owner:)`.
    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?,
                owner: Epoch?) throws -> Durability {
        try settle(id, as: verdict, with: output)
    }

    /// A store that keeps no launch window installs nothing here and says so.
    ///
    /// Reported as `notCommitted` rather than thrown, and the direction matters:
    /// an authorisation nobody recorded must refuse the launch, so a store that
    /// cannot hold `launching` stops the spawn instead of quietly permitting one
    /// nothing could later account for.
    @discardableResult
    func launching(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        .notCommitted("\(id.value) is held by a store that keeps no launch window; "
            + "no launch was authorised")
    }

    /// See `launching(_:owner:)`. A store that never authorised a launch has no
    /// spawn to register, so nothing is installed and the caller is told — which
    /// leaves the guardian containing a process this store cannot account for,
    /// the only safe answer available to it.
    @discardableResult
    func spawned(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        .notCommitted("\(id.value) is held by a store that keeps no launch window; "
            + "the spawn was not registered")
    }

    /// A store that keeps no settlement apart from the ending installs nothing
    /// here and says so.
    ///
    /// Reported as `notCommitted` rather than thrown: the caller asked for
    /// something this store does not hold, and nothing on disk changed. A throw
    /// would say cowork broke, and a success would attest a write nobody made.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?) throws -> Durability {
        .notCommitted("\(id.value) is held by a store that keeps no settlement; nothing was installed")
    }

    /// A store that cannot retain usage may settle an observation-free ending,
    /// but it must refuse an observed one rather than silently dropping it.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?) throws -> Durability {
        guard usage == nil else {
            return .notCommitted("\(id.value) is held by a store that cannot retain usage evidence; nothing was installed")
        }
        return try settleEvidence(id, expecting: generation, output: output,
                                  containment: containment, sawEOF: sawEOF, owner: owner)
    }

    /// A store that cannot retain a continuation handle may settle an ending
    /// that captured none, and must refuse one that captured a handle rather
    /// than silently dropping it.
    ///
    /// The `usage` precedent exactly, and the direction matters for the same
    /// reason: a handle written nowhere is a `resume` that will be refused for a
    /// conversation the worker really did leave open, and a caller told
    /// "nothing was installed" can act on that while one told nothing cannot.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?,
                        continuationHandle: String?) throws -> Durability {
        guard continuationHandle == nil else {
            return .notCommitted("\(id.value) is held by a store that cannot retain a "
                + "continuation handle; nothing was installed")
        }
        return try settleEvidence(id, expecting: generation, output: output,
                                  containment: containment, sawEOF: sawEOF, owner: owner,
                                  usage: usage)
    }

    /// A store that cannot retain deliverables may settle an ending that
    /// reported none, and must refuse one that reported some rather than
    /// silently dropping them.
    ///
    /// The `continuationHandle` precedent exactly, and the direction matters for
    /// the same reason: a list written nowhere is a worker's report of what it
    /// made vanishing between the statement and every reader of the record, and
    /// a caller told "nothing was installed" can act on that while one told
    /// nothing cannot.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?,
                        continuationHandle: String?,
                        deliverables: [WorkerDeclaration.Deliverable]) throws -> Durability {
        guard deliverables.isEmpty else {
            return .notCommitted("\(id.value) is held by a store that cannot retain what a "
                + "worker reported producing; nothing was installed")
        }
        return try settleEvidence(id, expecting: generation, output: output,
                                  containment: containment, sawEOF: sawEOF, owner: owner,
                                  usage: usage, continuationHandle: continuationHandle)
    }

    /// See `settleEvidence(_:expecting:output:containment:sawEOF:owner:)`.
    @discardableResult
    func failSettlement(_ id: DispatchID, expecting generation: Generation,
                        because reason: String, owner: Epoch?) throws -> Durability {
        .notCommitted("""
            \(id.value) is held by a store that keeps no settlement, so the fault \
            (\(reason)) was not written down
            """)
    }

    /// A store that keeps no capture installs nothing here and says so.
    ///
    /// `notCommitted` rather than a throw, exactly as the settlement forms
    /// answer: nothing on disk is wrong, and the caller asked for something
    /// this store does not hold. Capture is only ever readable through a
    /// records ROOT, so a store with no root has no generation to name.
    @discardableResult
    func settleCapture(_ id: DispatchID, _ capture: CaptureState,
                       owner: Epoch?) throws -> Durability {
        .notCommitted("\(id.value) is held by a store that keeps no capture; nothing was installed")
    }

    /// A store that keeps no standing evidence installs nothing here and says
    /// so.
    ///
    /// `notCommitted` rather than a throw, exactly as the capture form answers:
    /// nothing on disk is wrong, and the caller asked for something this store
    /// does not hold. A carrier is only ever written under a records ROOT, so a
    /// store without one has no carrier to account for either.
    @discardableResult
    func noteStanding(_ id: DispatchID, _ standing: StandingEvidence,
                      owner: Epoch?) throws -> Durability {
        .notCommitted("\(id.value) is held by a store that keeps no standing evidence; "
            + "nothing was installed")
    }

    /// A store that holds no conversation decides nothing and installs nothing.
    ///
    /// `notCommitted` rather than a throw: nothing on disk is wrong, and the
    /// caller asked for something this store does not keep. A conversation that
    /// could not be written down is one no reply may be admitted against, which
    /// is exactly what an uncommitted answer tells the caller to do.
    @discardableResult
    func amending(_ id: DispatchID, owner: Epoch?,
                  _ decide: (DispatchRecord) throws -> DispatchRecord?) throws -> Durability {
        .notCommitted("\(id.value) is held by a store that keeps no conversation; "
            + "nothing was installed")
    }

    /// A store that keeps no teardown facts installs nothing here and says so.
    ///
    /// `notCommitted` rather than a throw, exactly as the capture and standing
    /// forms answer: nothing on disk is wrong, and the caller asked for
    /// something this store does not hold. The builder overrides this on the
    /// stores that do keep records — a fact nobody wrote down is a reclaim no
    /// later reader can account for.
    @discardableResult
    func noteTeardown(_ id: DispatchID, _ fact: TeardownFact,
                      owner: Epoch?) throws -> Durability {
        .notCommitted("\(id.value) is held by a store that keeps no teardown facts; "
            + "nothing was installed")
    }
}
