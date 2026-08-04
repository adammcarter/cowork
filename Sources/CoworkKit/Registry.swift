import Foundation

/// The one place an ending is decided.
///
/// Every claimant — a guardian reporting an exit, a cancellation, a deadline —
/// comes here, and the first one to commit is the dispatch's ending. What an
/// observation MEANS is not the observer's to say, which is what keeps an exit
/// cowork itself caused from being published as the worker's own failure
/// (ADR 018 clauses 4 and 5).
///
/// The exclusion that makes that true is the store's, not this actor's. Several
/// cowork servers run over one record root, so a decision serialised only in
/// memory would let two of them read one generation and both install an ending
/// (ADR 018 clause 15). This actor serialises the waiters and defers the ending
/// to the store's per-dispatch lock.
///
/// The composition root builds exactly one of these, and every dispatch it
/// serves is answerable to it.
public actor Registry {
    /// What became of a claim on a dispatch's ending.
    public enum Claim: Equatable, Sendable {
        /// The ending stood. Carries the generation it was installed at, and
        /// how much can be PROVEN about it — installed and durable are separate
        /// facts, and a caller that could not tell them apart would either
        /// refuse a visible ending or vouch for one that no flush survived
        /// (ADR 018 clause 17).
        case won(Generation, durability: Persistence)
        /// Carries the ending that stood. ONLY ever a terminal state — a
        /// non-terminal one here would contradict what "lost" means.
        case lost(terminal: DispatchState)
        /// The claim was never possible, which is a different fact from
        /// losing a race and a caller answers it differently.
        case refused(DispatchRecordRefusal)
        /// The ending did not reach the disk, so it authorises nothing. Killing
        /// a worker on the strength of this would leave a caller reading the
        /// pre-cancel state for work already dead.
        case persistenceFault(String)
    }

    /// What an authorised launch is told.
    public enum Authorisation: Equatable, Sendable {
        /// Go. Carries the token the spawn must register with, and how much can
        /// be PROVEN about the `launching` record behind it — which, since
        /// 2026-08-04, is only ever `committed`, because nothing weaker
        /// authorises a launch. The proof is carried rather than assumed, so a
        /// caller reads what the store actually established instead of trusting
        /// that the rule held on the way here (ADR 018 clause 17).
        case proceed(LaunchToken, durability: Persistence)
        /// An ending already won, so nothing is ever launched for this
        /// dispatch. ONLY a terminal state, and permanent: for an argv backend
        /// the spawn IS the disclosure of the task, and no later kill takes it
        /// back. This is the half of the launch race that can actually be won.
        case terminal(DispatchState)
        /// Nothing may spawn on this. Either the authorisation was never
        /// installed, or it was installed and the flush that would prove it
        /// failed — one answer for both, because what a spawn needs is not a
        /// record a reader can see but one the disk has promised to keep. A
        /// worker running on an authorisation nothing can vouch for is work
        /// nothing can later account for, and a restart could find a queued
        /// record with a process already holding its task.
        case persistenceFault(String)
    }

    /// What a guardian that has already spawned is told.
    ///
    /// Every case is an instruction, because by the time this is answered a
    /// process may exist and something must be done about it.
    public enum Registration: Equatable, Sendable {
        /// The worker is cowork's and the record says so. Carries the
        /// generation `running` was installed at, and what can be proven about
        /// it.
        case `continue`(Generation, durability: Persistence)
        /// An ending won while the guardian was inside the spawn syscall.
        /// Carries the ending that stood, and the guardian contains BEFORE any
        /// further parent-side work — the spawn cannot be un-made, so obeying
        /// the ending promptly is all that is left.
        case terminateBecause(DispatchState)
        /// The registration could not be honoured: no live slot, a token that
        /// is not this slot's, or a write that did not land. Cowork cannot
        /// account for whatever was spawned, so it must not be left running.
        case containBecauseRegistrationFailed(String)
    }

    /// The registry declined because it is leaving.
    ///
    /// Its own error rather than a record fault, because nothing was attempted
    /// and nothing on disk is wrong. A caller told "cowork could not write
    /// this" would go looking for a broken store.
    public enum Refusal: Error, Equatable, Sendable {
        /// Admitted nothing: the drain has begun. A dispatch accepted during it
        /// appears in no snapshot, so it is neither claimed nor commanded, and
        /// its worker outlives the process that promised to own it.
        case shuttingDown(DispatchID)
    }

    private let records: any DispatchRecords
    /// The epoch every record this registry writes is answerable to. Without it
    /// a live record is unowned, and an unowned record is one no later process
    /// can tell apart from work whose owner has gone (ADR 018 clause 15).
    private let owner: Epoch

    /// Everyone waiting on a dispatch to be finished with, by dispatch and then
    /// by the ticket the waiter was given.
    ///
    /// Keyed by ticket rather than held in a list because a timeout must remove
    /// exactly its own waiter. Removing by position would expire whichever
    /// waiter happened to be first, so a caller that asked for five seconds
    /// could be released by somebody else's two hundred milliseconds.
    private var waiting: [DispatchID: [Ticket: CheckedContinuation<Void, Never>]] = [:]
    private var nextTicket: Ticket = 0

    /// Every dispatch this registry is holding a worker for, and the token that
    /// authorised it.
    ///
    /// A slot is taken at AUTHORISATION and given up only once the dispatch has
    /// genuinely settled — verdict and evidence both. Taking it at registration
    /// instead would leave a window an immediate-exit worker fits inside: it can
    /// run, finish and be settled before it was ever recorded, after which the
    /// registry holds a slot for a dispatch that is already over, and a shutdown
    /// counts a worker nobody can command.
    private var live: [DispatchID: LaunchToken] = [:]

    /// The guardian carrying out each dispatch's endings.
    ///
    /// Held here because an ending has to be CAUSED as well as decided, and the
    /// guardian is the only thing that owns the worker's identity. It is given
    /// up alongside the slot, on the same rule: while there is still a worker
    /// this process is answerable for, there must still be something able to
    /// stop it.
    private var guardians: [DispatchID: Guardian] = [:]

    /// The task waiting out each dispatch's ceiling.
    ///
    /// Held here rather than left to whoever started it, because a ceiling that
    /// nothing can reach is one nothing can call off: an ordinary worker
    /// finishes in seconds and its supervisor would go on sleeping the whole
    /// hour it was given, one per dispatch, for as long as this process lives.
    /// Nothing about that is visible in a record — the ending is right, and a
    /// resident server simply grows all day.
    ///
    /// It is given up alongside the slot and the guardian, on the same rule and
    /// in the same place, so the three cannot drift apart.
    private var supervisors: [DispatchID: Task<Void, Never>] = [:]

    /// Whether this registry has begun leaving. Set in the same turn as the
    /// shutdown snapshot and never cleared: a registry that is going does not
    /// come back, and a dispatch admitted after the snapshot would be one
    /// nothing in the drain accounts for.
    private var stopping = false

    /// One waiter's claim on its own continuation. A counter and not a UUID:
    /// it is read only inside this actor, and uniqueness within one process is
    /// the whole of what it has to promise.
    private typealias Ticket = UInt64

    public init(records: any DispatchRecords, owner: Epoch) {
        self.records = records
        self.owner = owner
    }

    /// Write a dispatch down before anything is spawned, and answer with the
    /// identifier callers will name it by.
    ///
    /// Throws rather than returning when nothing was installed. An identifier
    /// published on the strength of a write that did not happen is a dispatch
    /// the caller can ask about and cowork has no record of (ADR 016 clause 10).
    @discardableResult
    public func admit(_ record: DispatchRecord) throws -> DispatchID {
        guard !stopping else {
            // Refused rather than accepted into a registry that is leaving.
            // Shutdown has already taken its snapshot, so a dispatch written
            // down now is one nothing will claim and nothing will command —
            // and its worker would outlive the process that promised to hold
            // it.
            throw Refusal.shuttingDown(record.id)
        }
        let durability = try records.write(record, owner: owner)
        if case let .notCommitted(because) = durability {
            throw DispatchRecordFault.cannotWrite(because)
        }
        return record.id
    }

    /// Something has been handed the task: `queued` becomes `running`.
    ///
    /// The durability is returned rather than swallowed because the caller is
    /// about to act on it. A hand-over that is visible but unproven still means
    /// a worker holds the task, and that is a different decision from one that
    /// was never installed at all.
    @discardableResult
    public func handedOver(_ id: DispatchID) throws -> Durability {
        try records.start(id, owner: owner)
    }

    /// Decide whether this dispatch may be launched, and write that decision
    /// down before anything is spawned.
    ///
    /// **Nothing here may suspend**, for the reason `claim` gives and one more.
    /// The slot is reserved in the same turn as the authorisation, so there is
    /// no instant in which a launch has been permitted and the registry does not
    /// know it — which is exactly the instant a worker that exits immediately
    /// would finish inside.
    ///
    /// The `launching` record comes first and the answer second, because the two
    /// orderings without it both lie: persist `running` before the spawn and
    /// status reports a worker that does not exist; persist it after and status
    /// reports `queued` while a process already holds the task, since a CLI
    /// worker takes its task in argv and the spawn IS the disclosure
    /// (ADR 018 clause 14).
    public func authorizeLaunch(_ id: DispatchID) -> Authorisation {
        guard !stopping else {
            // ENDED, not merely refused a launch. A dispatch admitted a moment
            // before the drain would otherwise take a live slot the snapshot
            // never saw, and its worker would outlive the process that promised
            // to hold it. Refusing the launch alone leaves the record sitting
            // `queued` with nobody coming to finish it, so the ending is
            // claimed here and the caller is told which one stood.
            switch claim(id, Self.abandoned) {
            case .won:
                // Settled as well as ended. Nothing was spawned, so no
                // transcript is coming, and a record left `pending` would hold
                // every waiter for ever on evidence nobody is going to send.
                settleWithoutAWorker(id)
                return .terminal(.cancelled)
            case let .lost(terminal):
                // Somebody else's ending already stands. It is the one the
                // caller is owed, not the one this drain would have written.
                return .terminal(terminal)
            case let .refused(refusal):
                return .persistenceFault("\(refusal)")
            case let .persistenceFault(because):
                // No ending reached the disk, so nothing may be reported as
                // terminal — a caller told the dispatch was cancelled would
                // read a record that still says otherwise.
                return .persistenceFault(because)
            }
        }
        do {
            switch try records.launching(id, owner: owner) {
            case .committed:
                return authorised(id, durability: .committed)
            case let .installedButNotFlushed(_, because):
                // REFUSED, reversing the decision that stood here until
                // 2026-08-04. The old reasoning was about visibility and it was
                // not silly: the record is renamed into place, so every reader
                // already sees `launching`, and refusing strands that visible
                // state with nothing running behind it.
                //
                // What it missed is irreversibility. Authorising a launch is
                // the most irreversible act cowork performs — for an argv
                // backend the spawn IS the disclosure of the task, and no later
                // kill takes it back — and a record whose flush failed is one
                // the disk has already said it could not keep. Disclosing a task
                // on that would rest the least reversible act on the weakest
                // evidence the store holds. A stranded `launching` is
                // recoverable; owner loss reconciles it. A disclosed task is
                // not.
                //
                // An ENDING is a different act and is deliberately NOT treated
                // this way: see `claim`, where the same durability still wins.
                return .persistenceFault(because)
            case let .notCommitted(because):
                // Nothing spawns. This also catches a second authorisation for
                // one dispatch, which the store installs nothing for: both are
                // reasons the caller must not launch, and the message says
                // which happened.
                return .persistenceFault(because)
            }
        } catch let refusal as DispatchRecordRefusal {
            guard case let .alreadyTerminal(_, state) = refusal else {
                // Every other refusal — an unknown record, a damaged one — is a
                // launch cowork cannot account for. There is no case here for
                // it, and the safe direction is the one that spawns nothing.
                return .persistenceFault("\(refusal)")
            }
            // An ending committed before the launch was authorised, so the
            // spawn is prevented outright. This is the promise that can be
            // kept, and for an argv backend it is the only one worth anything.
            return .terminal(state)
        } catch {
            return .persistenceFault("\(error)")
        }
    }

    /// A guardian has spawned the worker this dispatch authorised, and is
    /// finding out what happened while it did.
    ///
    /// No pid and no pgid, deliberately. The guardian owns the worker's identity
    /// for its whole life, and a bare number handed to a second component is
    /// what let a later signal reach a stranger once the identifier had been
    /// freed. What the registry needs is not the number but the fact.
    ///
    /// It does not attempt to PREVENT a spawn that raced an ending. Actor
    /// isolation cannot order a resumed launch continuation behind a message
    /// sent later, so a claim landing during the syscall may well arrive after
    /// the process exists. Registration is where that race is settled instead:
    /// the ending is learned here and the guardian contains on it.
    ///
    /// **Nothing here may suspend**, for the reason `claim` gives: the store
    /// reads, checks and installs as one step under the dispatch's lock, and
    /// every call around it is synchronous.
    public func registerSpawn(_ id: DispatchID, token: LaunchToken) -> Registration {
        guard live[id] == token else {
            // An ending that has already been carried out gives the slot up, so
            // a launch still in flight for that dispatch arrives here holding a
            // token matching nothing. It is answered as the ending it is rather
            // than as a failed registration: telling a launch its token was
            // wrong is what reported a caller's cancellation back as a spawn
            // fault, and the dispatch it names ended perfectly properly. A
            // genuinely stale guardian gets the same answer, and should — a
            // worker held for a dispatch that has ended must go either way.
            if let current = try? records.record(id), current.state.isTerminal {
                return .terminateBecause(current.state)
            }
            // The token is what ties this spawn to the authorisation that
            // permitted it. A guardian left over from an earlier attempt would
            // otherwise register over a slot it no longer owns, and the registry
            // would hold the identity of one worker while another ran
            // unattended.
            return .containBecauseRegistrationFailed(
                "\(id.value) has no live launch matching this token; nothing was registered")
        }
        do {
            switch try records.spawned(id, owner: owner) {
            case let .committed(generation):
                return .`continue`(generation, durability: .committed)
            case let .installedButNotFlushed(generation, _):
                // A worker exists and every reader can see that it does. The
                // uncertainty is only whether the record survives a power cut,
                // and containing a live worker over that would throw away work
                // that is going perfectly well (ADR 018 clause 17).
                return .`continue`(generation, durability: .uncertain)
            case let .notCommitted(because):
                // A process exists that cowork could not write down. Leaving it
                // running would be a worker nothing can later account for.
                return .containBecauseRegistrationFailed(because)
            }
        } catch let refusal as DispatchRecordRefusal {
            guard case let .alreadyTerminal(_, state) = refusal else {
                return .containBecauseRegistrationFailed("\(refusal)")
            }
            // The claim landed while the guardian was inside the spawn. The
            // ending stands and the worker must go.
            return .terminateBecause(state)
        } catch {
            return .containBecauseRegistrationFailed("\(error)")
        }
    }

    /// Whether this registry is still holding a worker for this dispatch.
    ///
    /// True from the moment a launch is authorised — before the spawn, not
    /// after it — until the dispatch has genuinely settled. Anything that counts
    /// live work, shutdown most of all, asks this rather than the record,
    /// because a record cannot say whether THIS process is the one holding the
    /// worker.
    public func isLive(_ id: DispatchID) -> Bool {
        live[id] != nil
    }

    /// Whether this registry is still waiting out this dispatch's ceiling.
    ///
    /// A fact about what this process is watching, not about the record: a
    /// dispatch that ended long ago still has a supervisor until something
    /// takes it away, and that gap between "over" and "no longer watched" is
    /// exactly what a resident server accumulates. Anything counting what
    /// cowork is holding open asks this, because no record can answer it.
    public func isSupervising(_ id: DispatchID) -> Bool {
        supervisors[id] != nil
    }

    /// Hold the guardian that will carry out this dispatch's endings.
    ///
    /// The registry decides an ending; the guardian performs it. Without this
    /// the two halves of ADR 018 clause 7 sit in different objects that cannot
    /// reach each other, and a cancellation would be a record change nobody
    /// acted on — a dispatch reported `cancelled` with its worker still running.
    ///
    /// Taking the guardian on also takes its ceiling. Two enforcers of one
    /// deadline is the defect: a guardian killing at its own ceiling signals
    /// before any ending has been claimed, and the exit that produces then
    /// reaches this record as an ordinary signalled failure.
    public func attach(_ guardian: Guardian, to id: DispatchID) async {
        guardians[id] = guardian
        await guardian.cedeCeiling()
    }

    /// An ending already stands for this dispatch, and the guardian that can
    /// carry it out has only just arrived.
    ///
    /// The launch is the one place an ending can be committed while this
    /// registry holds no guardian: a claim that lands between the authorisation
    /// and the spawn returning has nothing to command, so it leaves the
    /// containment to the launch that is about to report back. This is that
    /// report.
    ///
    /// The registry performs it rather than the launch, because the launch has
    /// nowhere to put the result. A dispatcher that terminated the guardian
    /// itself would throw away the containment, the transcript and the EOF
    /// state, and the record would say `unchecked` — nobody looked — about a
    /// worker cowork had just killed.
    public func carryOutStandingEnding(_ id: DispatchID, because ending: DispatchState) async {
        guard let guardian = takeGuardian(of: id) else {
            // Whoever won the claim already took it and is stopping the worker
            // now. A second termination would settle the same record twice,
            // over evidence whose waiters have already gone.
            return
        }
        await carryOut(Self.cause(of: ending), with: guardian, for: id)
    }

    /// A caller has asked for this dispatch to stop.
    ///
    /// **The ending is durable before anything is signalled** (ADR 018 clause
    /// 7). The worker cowork stops is killed by a signal of cowork's own, and
    /// the guardian reports that exit honestly — so if the exit reached this
    /// registry before the reason did, the record would say the worker failed
    /// and cowork would have published its own action as the worker's fault.
    /// Claiming first makes the exit observation lose by construction rather
    /// than by timing.
//: @use-case:dispatch.lifecycle.a_caller_can_stop_a_dispatch_and_reads_back_coworks_own_ending
    public func cancel(_ id: DispatchID) async -> Claim {
        await end(id, Self.cancelled, causing: .cancelled)
    }

    /// Start waiting out this dispatch's ceiling, and keep hold of the waiting.
    ///
    /// The registry starts it rather than the caller, because the ceiling has to
    /// be callable off and only whoever holds the task can call it off. A
    /// dispatcher spawning its own bare task hands the registry a sleep it
    /// cannot reach, and every worker that finishes early leaves one behind.
    ///
    /// Nothing is watched for a dispatch this registry no longer holds a worker
    /// for: it has already settled, so a ceiling for it would enforce nothing
    /// and expire an hour later against an ending that has long since stood.
    ///
    /// The task holds this registry weakly, so a waiting ceiling never keeps
    /// alive the thing it is waiting for.
    public func beginSupervisingDeadline(of id: DispatchID) {
        guard live[id] != nil else { return }
        supervisors[id] = Task { [weak self] in
            guard let self else { return }
            await self.superviseDeadline(of: id)
        }
    }

    /// Run this dispatch's total ceiling, and decide what it means.
    ///
    /// Here rather than inside the guardian, and that is the correction this
    /// makes. A guardian enforcing its own deadline kills on nobody's
    /// authority, and the exit its own signal produces is then published as
    /// `failed` — the same untruth cancellation was taught not to tell, wearing
    /// the timeout's name (ADR 018 clause 8).
    ///
    /// The child is asked about before anything is claimed. "Whichever finished
    /// first" answers which continuation the scheduler resumed, not which event
    /// happened, so a worker that finished a microsecond inside its ceiling
    /// with only its exit notice running late would be recorded as having
    /// overrun.
    public func superviseDeadline(of id: DispatchID) async {
        guard let guardian = guardians[id] else { return }
        // Whatever the worker has left, not the whole bound: a supervisor that
        // arrives late must not hand a running worker a fresh ceiling
        // (ADR 019 clause 4).
        guard let ceiling = await guardian.untilCeiling else { return }
        try? await Task.sleep(for: ceiling)

        if let exit = await guardian.endingIfAlreadyOver() {
            // It ended on its own account inside the ceiling. Its real outcome
            // is submitted instead, because a timeout claimed over a worker
            // that finished in time is cowork stating something untrue about
            // work that was fine.
            await observed(id, exit: exit)
            return
        }
        _ = await end(id, Self.overran, causing: .timedOut)
    }

    /// A guardian reports how its worker ended.
    ///
    /// An observation and never a decision (ADR 018 clause 4). What an exit
    /// MEANS is settled here, against whatever else has already been committed:
    /// an exit produced by cowork's own signal arrives at a record that was
    /// decided before the signal was sent, and loses to it.
    public func observed(_ id: DispatchID, exit: ExitStatus) async {
        let guardian = guardians[id]
        let run = await guardian?.settled()
            ?? CompletedRun(exitStatus: exit.code, standardOutput: Transcript(text: ""),
                            terminatedBySignal: exit.wasSignalled)
        // Read BEFORE the claim, because what the worker said about its own
        // ending is part of what this observation means. Without it every
        // dispatch is judged by its exit status alone, and `needs_input` and
        // `blocked` are named in the vocabulary and reachable by nothing
        // (ADR 026 clause 2).
        let final = await guardian?.completion
        let verdict = Self.verdict(of: run, declaring: final?.declaration ?? .none)
        guard case .won = claim(id, verdict) else {
            // Somebody else's ending stands, and whoever claimed it settles its
            // own evidence from this same guardian. Settling here as well would
            // be a second settlement written over the first, and the waiters it
            // released have already gone.
            return
        }
        settleEvidence(id,
                       output: RetainedOutput(standardOutput: run.standardOutput,
                                              standardError: run.standardError),
                       containment: final?.containment ?? .unchecked,
                       sawEOF: final?.sawEOF ?? .unknown)
    }

    /// A guardian reports that the launch itself failed, so no worker outcome
    /// will ever be observed.
    ///
    /// Ends `failed` directly from `queued` or `launching`, which ADR 018
    /// clause 1 permits for a launch failure that was OBSERVED. The distinction
    /// is the whole of it: this is somebody watching a spawn fail, not a later
    /// process guessing what a `launching` record meant.
    ///
    /// The claim is returned rather than swallowed because a caller may have two
    /// failures to report at once. A launch that failed AND an ending that could
    /// not be written are independent facts, and the second is the more serious:
    /// told only about the first, a caller would not know that `status` is about
    /// to go on claiming a worker that never existed is still running.
    ///
    /// A launch can fail with a worker already spawned — a registration cowork
    /// could not write down leaves a live process it cannot account for — so
    /// this takes the same shape as every other ending cowork causes rather than
    /// asserting that nothing ran. A worker cowork then killed is owed a record
    /// of what that kill produced, exactly like a cancelled one.
    @discardableResult
    public func observedLaunchFailure(_ id: DispatchID, because reason: String) async -> Claim {
        let verdict = Verdict(state: .failed,
                              diagnostics: ["launch.failed", "reason=\(reason)"],
                              strength: .exitCodeOnly)
        let outcome = claim(id, verdict)
        let guardian = takeGuardian(of: id)
        switch outcome {
        case .won, .lost:
            // An ending stands, and it is owed whatever this launch really
            // produced — a worker cowork killed, or the honest nothing of a
            // launch that never made one. Settled on a lost claim as well as a
            // won one, because the ending that beat this one may be a claim
            // that won inside the launch window: it left its evidence to the
            // containment this launch was going to perform, and if no worker
            // was spawned then nothing else is coming.
            if let guardian {
                await carryOut(Self.cause(of: .failed), with: guardian, for: id)
            } else {
                settleWithoutAWorker(id)
            }
        case .refused, .persistenceFault:
            // No ending reached the disk, so nothing may be installed as
            // evidence for one: a record marked settled while it still says a
            // launch is in flight explains a decision nobody made (ADR 018
            // clause 7, inverted). A worker cowork cannot account for is still
            // stopped — that is the one thing this path may not leave undone.
            _ = await guardian?.terminate(Self.cause(of: .failed))
        }
        return outcome
    }

    /// End every dispatch this process is still holding, and stop taking more.
    ///
    /// **Two phases, and the split is the point.** The first is one actor turn
    /// with no suspension in it: the door closes, the live slots are snapshotted
    /// and every eligible ending is claimed. Claiming one dispatch and then
    /// awaiting its termination before claiming the next lets a short-lived
    /// worker settle on its own in between, so which dispatches the shutdown
    /// accounts for becomes a matter of dictionary order and scheduling.
    ///
    /// Only the guardians whose claim WON are commanded. A claim that could not
    /// be written authorises nothing: killing on an ending nobody recorded
    /// leaves a caller reading the pre-shutdown state for work that is already
    /// dead (ADR 018 clause 7, inverted).
//: @use-case:dispatch.lifecycle.cowork_leaving_takes_every_worker_with_it
    public func shutdown() async {
        stopping = true
        // The ceilings go with the door, in the same turn and before anything
        // is claimed. Every dispatch this registry holds is about to be ended
        // outright, so no ceiling here has anything left to enforce, and one
        // left sleeping would outlive the drain it was meant to protect.
        for supervisor in supervisors.values { supervisor.cancel() }
        supervisors.removeAll()
        var commanding: [(id: DispatchID, guardian: Guardian)] = []
        for id in live.keys {
            guard case .won = claim(id, Self.abandoned) else { continue }
            guard let guardian = takeGuardian(of: id) else {
                // Claimed, and NOT walked past. A dispatch past authorisation
                // and not yet attached is live, guardian-less, and stopped by
                // nobody — walking past it is how cowork exited reporting a
                // clean drain with its worker still running. The ending is
                // claimed here instead, so the registration that follows is
                // refused and the launch contains on its way out. Nothing is
                // settled, because that containment is still coming.
                continue
            }
            commanding.append((id, guardian))
        }

        // Outside that turn, and concurrently. Each guardian owes its worker a
        // bounded grace before the kill, and serialising the graces would make
        // the drain as long as the sum of them.
        await withTaskGroup(of: Void.self) { group in
            for stopped in commanding {
                group.addTask {
                    await self.carryOut(.shutdown, with: stopped.guardian, for: stopped.id)
                }
            }
        }
    }

    /// Claim this dispatch's ending, and be told whether it stood.
    ///
    /// **Nothing here may suspend.** An actor is re-entrant at every suspension
    /// point, so an `await` between reading a record and committing over it
    /// would let a second claim run in the gap, read the same non-terminal
    /// state, and win as well — two endings published for one dispatch, which
    /// is ADR 018 clause 5 failing inside the one component that exists to
    /// uphold it. So this registry does not read first at all: the store's
    /// `settle` reads, checks and installs as one step under the dispatch's
    /// lock, and every call around it is synchronous. Every line below must
    /// stay that way.
    public func claim(_ id: DispatchID, _ verdict: Verdict) -> Claim {
        do {
            switch try records.settle(id, as: verdict, with: nil, owner: owner) {
            case let .committed(generation):
                return .won(generation, durability: .committed)
            case let .installedButNotFlushed(generation, _):
                // A win, and deliberately — the asymmetry with `authorizeLaunch`,
                // which refuses the identical durability, is the decision and
                // not an oversight. The record is renamed into place, so every
                // reader sees the ending and will act on it: the worker must
                // therefore die, or the visible state is a lie. A kill is
                // recoverable in a way disclosure is not, so where a launch
                // refuses on doubt an ending proceeds on it. What is uncertain
                // is only whether the ending survives a power cut, and that
                // travels with the answer instead of deciding it
                // (ADR 018 clause 17).
                return .won(generation, durability: .uncertain)
            case let .notCommitted(because):
                return .persistenceFault(because)
            }
        } catch let refusal as DispatchRecordRefusal {
            guard case let .alreadyTerminal(_, state) = refusal else {
                // Illegal endings and unknown records come back as refusals.
                // Reporting them as a lost race would put a NON-TERMINAL state
                // inside `lost`, which contradicts what losing means, and would
                // tell a claimant somebody beat it to an ending nobody reached.
                return .refused(refusal)
            }
            // The store refuses `alreadyTerminal` only against a record it read
            // as terminal under the lock, so this is the one refusal that can
            // honestly become `lost`.
            return .lost(terminal: state)
        } catch {
            // Anything the store could not write. It authorises nothing, so it
            // must not be dressed up as either a win or a refusal.
            return .persistenceFault("\(error)")
        }
    }

    /// Write down the evidence that arrives after the ending has been
    /// committed, and release everyone waiting on this dispatch.
    ///
    /// A failed write becomes a settlement fault rather than silence. The
    /// waiters are released either way: a fault is an answer, and holding them
    /// on a record that will never settle is not (ADR 018 clause 17).
    ///
    /// **Once, exactly as an ending is claimed once.** The generation is re-read
    /// on every call, so it always matches and would always install — two paths
    /// can reach one ending, and the second arriving with nothing to say would
    /// replace a real transcript with `nil` and a `fault` containment with
    /// `unchecked`, after the waiters the first released had already gone. The
    /// record's own settlement is what closes the door, because whether this is
    /// the second call is a fact about the record and not about the caller.
//: @use-case:dispatch.lifecycle.the_evidence_for_an_ending_is_settled_once_and_never_silently
    public func settleEvidence(_ id: DispatchID, output: RetainedOutput?,
                               containment: Containment, sawEOF: SawEOF) {
        defer {
            relinquishIfSettled(id)
            release(id)
        }
        do {
            guard let current = try records.record(id) else { return }
            guard current.settlement == .pending else { return }
            let durability = try records.settleEvidence(
                id, expecting: current.generation, output: output,
                containment: containment, sawEOF: sawEOF, owner: owner)
            guard case let .notCommitted(because) = durability else { return }
            noteSettlementFault(id, because: because)
        } catch {
            noteSettlementFault(id, because: "\(error)")
        }
    }

    /// The worker's final evidence is not coming, and this is why.
    ///
    /// `because` reaches the store and goes no further into the record.
    /// `Settlement` has no room for a reason, and the obvious place to put one —
    /// the verdict's diagnostics — is the one place it must not go, because
    /// evidence explains an ending and never revises it (ADR 018 clause 5). A
    /// waiter learns that the evidence is not coming; why is the station log's
    /// to carry when there is one.
    public func recordSettlementFault(_ id: DispatchID, because reason: String) {
        defer {
            relinquishIfSettled(id)
            release(id)
        }
        noteSettlementFault(id, because: reason)
    }

    /// Wait for this dispatch to be finished with, or for `limit` to run out.
    ///
    /// Finished means SETTLED, not merely ended. A record whose ending has won
    /// but whose transcript has not arrived is incomplete while looking final,
    /// and a caller who reads `wait` as "collect the result" would be handed a
    /// cancellation with no output and containment still pending, after which
    /// the same record materially changes.
    ///
    /// The limit bounds how long this CALL blocks and never the dispatch
    /// (ADR 019 clause 7). Expiry answers with the record as it is right now —
    /// the live state, never an invented ending — and cancels nothing.
    ///
    /// `nil` means there is nothing here to wait for: no such dispatch, or a
    /// record this store cannot read.
//: @use-case:dispatch.observe.a_caller_can_wait_for_an_ending_and_giving_up_stops_nothing
    public func wait(_ id: DispatchID, for limit: Duration) async -> DispatchRecord? {
        guard let current = try? records.record(id) else { return nil }
        guard !isFinished(current) else { return current }

        let ticket = nextTicket
        nextTicket += 1
        // Isolated to this actor rather than detached, so the expiry lands as an
        // ordinary turn behind whatever else is in flight. A timeout running
        // concurrently with a settlement would be two claims on one waiter's
        // continuation, and resuming a continuation twice traps.
        let expiry = Task { [self] in
            try? await Task.sleep(for: limit)
            expire(ticket, of: id)
        }
        // The lost wakeup this closes: read the record, find it live, then
        // register — and a settlement landing in between is never seen, so the
        // call waits out its whole timeout on work that finished. There is no
        // `await` between the read above and this registration, and the body of
        // `withCheckedContinuation` runs on this actor before the suspension
        // takes effect, so the read and the registration are one turn and
        // nothing can settle inside it.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting[id, default: [:]][ticket] = continuation
        }
        expiry.cancel()
        // Re-read rather than carrying a record through the resume. Whoever
        // released this waiter wrote something, and the timeout wrote nothing
        // at all — only the store knows which, and only now.
        return try? records.record(id)
    }

    /// What cowork holds about this dispatch. A read and nothing more: nothing
    /// is decided on how fresh it was.
    public func record(_ id: DispatchID) throws -> DispatchRecord? {
        try records.record(id)
    }

    // MARK: -

    /// The one protocol for every ending cowork itself causes: claim it, and
    /// carry it out only if the claim stood.
    ///
    /// Cancellation and the ceiling share this rather than each having their
    /// own. An earlier shape gave the ordering to cancellation alone and left
    /// the deadline killing on its own authority, which is the same untruth
    /// under a different name (ADR 018 clauses 7 and 8).
    ///
    /// Nothing is commanded on anything but a win. `persistenceFault` is the
    /// inverse lie — a worker stopped on an ending nobody can read back — and
    /// `lost` means somebody else's ending stands, which this must not signal
    /// over.
    private func end(_ id: DispatchID, _ verdict: Verdict,
                     causing cause: Guardian.Cause) async -> Claim {
        let outcome = claim(id, verdict)
        guard case .won = outcome else { return outcome }
        guard let guardian = takeGuardian(of: id) else {
            guard !isLive(id) else {
                // A launch is in flight, so this ending has no guardian YET and
                // one is coming. Nothing is settled and the slot is kept: giving
                // the slot up here is what made the registration that followed
                // report a caller's cancellation back to them as a spawn fault,
                // with the worker killed by the launch and its transcript thrown
                // away. The containment is coming; the evidence waits for it.
                return outcome
            }
            settleWithoutAWorker(id)
            return outcome
        }
        await carryOut(cause, with: guardian, for: id)
        return outcome
    }

    /// Take the guardian for this dispatch, and with it the duty to stop the
    /// worker it holds.
    ///
    /// Taking it out of the table is what keeps a containment single. One
    /// ending can be reached both by whoever won the claim and by the launch
    /// that learns of it at registration, and two carrying it out would
    /// terminate one worker twice and write a second settlement over the first
    /// — after the waiters that first settlement released have already gone.
    ///
    /// It does not weaken the rule that a worker cowork is answerable for must
    /// always have something able to stop it: whoever takes the guardian is
    /// that something, and is already stopping it.
    private func takeGuardian(of id: DispatchID) -> Guardian? {
        defer { guardians[id] = nil }
        return guardians[id]
    }

    /// Why a worker is being stopped, read off the ending that already stands.
    ///
    /// Nothing here decides it and the guardian decides it even less: the
    /// ending was committed by whoever won the claim, and this only spells it
    /// in the vocabulary the guardian performs (ADR 018 clauses 4 and 5).
    /// Anything that is not the ceiling is carried out as a cancellation,
    /// because every other way cowork ends a dispatch it is holding is somebody
    /// asking for it to stop.
    private static func cause(of ending: DispatchState) -> Guardian.Cause {
        switch ending {
        case .timedOut: .timedOut
        default: .cancelled
        }
    }

    /// Carry out an ending that has already been committed, and write down what
    /// it produced.
    ///
    /// The cause is passed on rather than decided here: the guardian never
    /// chooses why a worker is being stopped, it only performs what the claim
    /// already settled (ADR 018 clauses 4 and 5).
    private func carryOut(_ cause: Guardian.Cause, with guardian: Guardian,
                          for id: DispatchID) async {
        let containment = await guardian.terminate(cause)
        // Waited for as well as stopped. A terminal record whose transcript has
        // not arrived is incomplete while looking final, and `wait` is entitled
        // to hold until both are in (ADR 018 clause 17).
        let run = await guardian.settled()
        settleEvidence(id,
                       output: RetainedOutput(standardOutput: run.standardOutput,
                                              standardError: run.standardError),
                       containment: containment,
                       sawEOF: await guardian.completion?.sawEOF ?? .unknown)
    }

    /// Settle an ending that had no worker behind it.
    ///
    /// A claim that wins for a dispatch nothing was spawned for still has to
    /// settle. `wait` waits for the ending AND its evidence, so a record left
    /// `pending` here would hold every waiter for ever on a transcript nobody
    /// is going to send. `unchecked` and `unknown` are the honest pair — the
    /// same two ADR 018 clause 16 gives owner loss, and for the same reason:
    /// they say what was never checked instead of implying it was.
    private func settleWithoutAWorker(_ id: DispatchID) {
        settleEvidence(id, output: nil, containment: .unchecked, sawEOF: .unknown)
    }

    /// What a worker's ending amounted to, weighed against its own account of it.
    ///
    /// A refusal reaches the DIAGNOSTICS and never the state. Cowork cannot act
    /// on a statement it could not attribute, so the exit status still decides;
    /// but dropping the refusal would present a contested or broken channel as a
    /// worker that simply did not use one, and the run whose channel broke is
    /// the run that needed it (ADR 026 clause 9).
    ///
    /// The ordering stays `Verdict.of`'s throughout: the deadline is settled
    /// there, before any of this, so a worker that declared and then hung past
    /// its ceiling is still `timed_out` rather than its own tidy question
    /// (ADR 026 clause 8).
    private static func verdict(of run: CompletedRun,
                                declaring declared: DeclarationChannel.Read) -> Verdict {
        switch declared {
        case .none:
            return Verdict.of(run)
        case let .declared(statement):
            return Verdict.of(run, declaring: statement)
        case let .refused(why):
            let judged = Verdict.of(run, declaring: nil)
            return Verdict(state: judged.state,
                           diagnostics: judged.diagnostics + [why],
                           strength: judged.strength)
        }
    }

    /// The ending a cancellation commits. `cancelled.requested` says who asked,
    /// which is the one thing that separates this from every other way a
    /// dispatch is stopped.
    private static let cancelled = Verdict(state: .cancelled,
                                           diagnostics: ["cancelled.requested"],
                                           strength: .exitCodeOnly)

    /// The ending a shutdown commits. `cancelled`, never `failed`: no worker
    /// outcome was observed at all, and the loss of the process holding a
    /// dispatch is an orchestrator event rather than something the worker did
    /// (ADR 018 clause 16).
    private static let abandoned = Verdict(state: .cancelled,
                                           diagnostics: ["cancelled.shutdown"],
                                           strength: .exitCodeOnly)

    /// The ending the ceiling commits. `deadline` names which limit was
    /// reached, so the diagnostics carry the cause without a terminal state per
    /// bound (ADR 018 clause 8).
    private static let overran = Verdict(state: .timedOut,
                                         diagnostics: ["deadline"],
                                         strength: .exitCodeOnly)

    /// Reserve the slot and mint the token that will register against it.
    ///
    /// Called only from `authorizeLaunch`, and only once the `launching` record
    /// is installed: an authorisation that was refused or lost must leave no
    /// slot behind, or a shutdown would wait on a worker nobody ever spawned.
    /// It cannot overwrite a live slot, because the store refuses to authorise a
    /// second launch for a dispatch that is already launching.
    private func authorised(_ id: DispatchID, durability: Persistence) -> Authorisation {
        let token = LaunchToken()
        live[id] = token
        return .proceed(token, durability: durability)
    }

    /// Give up the slot, but only once this dispatch is genuinely over.
    ///
    /// Over means the ending AND its evidence, which is the same rule `wait`
    /// keeps: a record whose verdict has won and whose transcript has not
    /// arrived is incomplete while looking final, and a worker may still be
    /// draining into it.
    ///
    /// A record this store cannot read keeps its slot. The two directions are
    /// not equally bad: a slot held is a worker shutdown will still try to
    /// command, while a slot dropped is one nobody can — so an unreadable record
    /// keeps the answer that leaves the worker reachable.
    private func relinquishIfSettled(_ id: DispatchID) {
        guard let current = try? records.record(id), isFinished(current) else { return }
        live[id] = nil
        // The guardian goes with the slot, on the same rule. While there is
        // still a worker this process is answerable for, there must still be
        // something able to stop it.
        guardians[id] = nil
        // And the ceiling goes with both, here and nowhere else. Released
        // anywhere earlier it would be a limit nobody enforces, which is the
        // worse of the two failures: an abandoned sleep costs memory, an
        // unenforced ceiling costs a worker that runs for ever.
        supervisors.removeValue(forKey: id)?.cancel()
    }

    /// Whether there is anything left to wait for.
    ///
    /// Both facts, not just the ending. A terminal record with a pending
    /// settlement is the case `wait` exists to keep waiting through.
    private func isFinished(_ record: DispatchRecord) -> Bool {
        record.state.isTerminal && record.settlement != .pending
    }

    /// Try to write down that the evidence is not coming.
    ///
    /// Best effort on purpose, and it never throws. This is already the path
    /// taken when a write failed, and a fault raised about a fault would only
    /// replace one silence with another — the waiters are released by the
    /// caller regardless.
    private func noteSettlementFault(_ id: DispatchID, because reason: String) {
        guard let current = try? records.record(id) else { return }
        _ = try? records.failSettlement(id, expecting: current.generation,
                                        because: reason, owner: owner)
    }

    /// Release everyone waiting on this dispatch.
    ///
    /// Each continuation is removed before it is resumed, so no waiter can be
    /// resumed twice — once by its settlement and once by the timeout that was
    /// still in flight — which traps in Swift rather than merely misbehaving.
    private func release(_ id: DispatchID) {
        guard let pending = waiting.removeValue(forKey: id) else { return }
        for continuation in pending.values { continuation.resume() }
    }

    /// One waiter's limit ran out.
    ///
    /// It removes its OWN waiter and nobody else's: the other callers waiting
    /// on this dispatch asked for their own limits, and expiring them here
    /// would end their waits on a clock they never set. Nothing about the
    /// dispatch is touched, because a caller giving up must not stop the work.
    private func expire(_ ticket: Ticket, of id: DispatchID) {
        guard let continuation = waiting[id]?.removeValue(forKey: ticket) else { return }
        if waiting[id]?.isEmpty == true { waiting[id] = nil }
        continuation.resume()
    }
}
