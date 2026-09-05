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
    /// Where sealed generations live, or `nil` for a store with no root.
    private let outputRoot: URL?
    /// The most every sealed generation under that root may occupy between
    /// them — `retention.sealed_bytes_total`, and the only thing in cowork that
    /// ever deletes a transcript.
    private let sealedCeiling: Int
    /// How long a sealed transcript may stay on the disk —
    /// `retention.ttl_seconds`, and the sweep's second reason to delete one.
    /// It reaches the registry because the registry is what seals, and a seal
    /// is one of the two moments the sweep runs.
    private let sealedAge: Int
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

    /// The tickets whose OWN limit is what released them.
    ///
    /// Recorded rather than inferred, and the difference matters: a wait can come
    /// back on a live dispatch because the session guard released it — a worker
    /// that wants a caller — and that has learned something entirely different
    /// from a wait that outlasted its ceiling. Reading the state back cannot tell
    /// those two apart.
    private var ranOut: Set<Ticket> = []
    /// How many waits on each dispatch have now run to their ceiling.
    ///
    /// This process's own count, and nothing durable: it is a tally of calls
    /// cowork answered, not a fact about the dispatch, and it is reported as
    /// such. A dispatch nobody has waited on twice is absent rather than zero.
    private var waitsRunOut: [DispatchID: Int] = [:]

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

    /// EVERY DISPATCH THIS SESSION EVER STARTED, and the reason it is separate
    /// from `live`.
    ///
    /// `live` is given up the moment a dispatch settles, which is exactly when
    /// the words its worker left behind become most likely to be unread: the
    /// worker said three things and finished, and nobody has looked. A nudge
    /// built from `live` would go quiet at that moment and the caller would
    /// never be told. This survives the ending, and it is a session's own list
    /// rather than a scan of the records root — a registry is held per session
    /// lineage, so what it admitted is what this session started, and the nudge
    /// costs a read per dispatch this session made rather than one per dispatch
    /// on the machine.
    private var everAdmitted: [DispatchID] = []

    /// How many of each worker's messages this caller has already been shown.
    ///
    /// The mark is a RENDERING and not a fetch: `DispatchStatus` carries the
    /// worker's words in full, so a caller that got one has seen them. In memory
    /// and per session, because "have I read this" is a fact about one reader
    /// and no other session's reading may silence this one's nudge. A monitor is
    /// a separate process with no registry, so watching a stream marks nothing —
    /// the two channels do not know about each other, and the nudge going quiet
    /// because somebody else was watching would be the worse failure.
    private var readByCaller: [DispatchID: Int] = [:]

    /// Where this registry says what it is doing, or `nil` for a registry
    /// nobody asked to speak. See `diagnose(with:)`.
    private var diagnostics: (any DiagnosticSink)?

    /// The guardian carrying out each dispatch's endings.
    ///
    /// Held here because an ending has to be CAUSED as well as decided, and the
    /// guardian is the only thing that owns the worker's identity. It is given
    /// up alongside the slot, on the same rule: while there is still a worker
    /// this process is answerable for, there must still be something able to
    /// stop it.
    private var guardians: [DispatchID: Guardian] = [:]

    /// The relay carrying out each endpoint dispatch's one request.
    ///
    /// Its own table beside the guardians' rather than a shared one, because
    /// the two hold different things and only one of them can be CONTAINED. A
    /// guardian owns a worker's identity and stopping it establishes something;
    /// a relay owns a receive, and cancelling it establishes only that cowork
    /// stopped waiting. Folding them together is how a record would come to say
    /// a provider was stopped when nothing of the kind was observed.
    ///
    /// It is given up alongside the slot, on the same rule as the guardian:
    /// while there is still a receive this process is answerable for, there
    /// must still be something able to reach it.
    private var relays: [DispatchID: EndpointRelay] = [:]

    /// The standing carrier each dispatch is holding, if it was given one.
    ///
    /// Held here because a carrier's life is the DISPATCH's: it is claimed
    /// before the launch and taken away when the dispatch settles, and this
    /// actor is the one authority over every ending. It is given up alongside
    /// the slot, on the same rule as the guardian — while there is still prose
    /// on disk this process put there, there must still be something able to
    /// take it away.
    private var carriers: [DispatchID: StandingCarrier] = [:]
    /// The MCP config file each live dispatch was given, held so whatever ends
    /// the dispatch is the same thing that takes the file away. Beside
    /// `carriers` and swept by the same three paths, because the two files have
    /// exactly one thing in common and it is their lifetime.
    private var toolServerConfigs: [DispatchID: CarriedFile] = [:]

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

    /// The task watching each live conversation: its turns, its declarations
    /// and its three bounds.
    ///
    /// Its own table beside the ceiling's rather than folded into it, because
    /// the two enforce different things and one must not stop while the other
    /// runs. It is given up with the slot and the guardian, on the same rule
    /// and in the same place, so the three cannot drift apart.
    private var sessions: [DispatchID: Task<Void, Never>] = [:]

    /// The task watching each live dispatch for a question its worker has
    /// STOPPED on.
    ///
    /// Its own table beside the session's, and started for EVERY dispatch
    /// rather than only a conversation's. A one-shot worker is the one most
    /// likely to hit a fork nobody anticipated, and it has `ask_parent` for
    /// exactly that; a watcher only sessions got would leave every one-shot
    /// worker's question sitting in a journal with nothing releasing the
    /// caller who could answer it.
    ///
    /// It is given up with the slot, the guardian and the ceiling, on the same
    /// rule and in the same place, so the four cannot drift apart.
    private var questionWatchers: [DispatchID: Task<Void, Never>] = [:]

    /// What each `resume-per-turn` conversation is holding between its turns:
    /// the handle the last one issued, the bounds it runs under, and everything
    /// its turns have said so far.
    ///
    /// Its own table beside the guardians' because it outlives them — a
    /// conversation of three turns has three guardians, one at a time, and the
    /// thing that makes those three one conversation is here. It is given up
    /// with the slot and the guardian, on the same rule and in the same place.
    private var conversations: [DispatchID: ResumePerTurnConversation] = [:]

    /// What starts the next turn of a `resume-per-turn` conversation. `nil` is
    /// a registry that cannot, which is every registry a unit test builds and
    /// the honest state for one nobody wired a dispatcher to.
    ///
    /// Attached rather than injected at construction only because the registry
    /// is built BEFORE the dispatcher that launches through it, and the
    /// dispatcher is built from it. The composition root wires it in the same
    /// breath as both.
    private var turnLauncher: (any SessionTurnLauncher)?

    /// The key this records root commits configured values under, minted on
    /// first use and read back thereafter.
    ///
    /// It lives here because the records root does, and the root is the scope
    /// the comparison spans: one process writes a commitment into a record and
    /// another recomputes it hours later, so a key that did not outlive a
    /// process would make every follow-up read as a rotation.
    private var commitment: ContinuationCommitment?

    /// Whether this registry has begun leaving. Set in the same turn as the
    /// shutdown snapshot and never cleared: a registry that is going does not
    /// come back, and a dispatch admitted after the snapshot would be one
    /// nothing in the drain accounts for.
    private var stopping = false

    /// What runs a settled dispatch's declared teardown, when this registry
    /// was given one. `nil` is teardown off.
    ///
    /// The trigger fires only on a COMMITTED `settleEvidence` install — never
    /// behind the settlement-pending guard, which passes on live interactive
    /// records, and a completed TURN must never tear anything down. Each run
    /// is a TRACKED task, and shutdown awaits the tracked set AFTER the drain
    /// group completes, so main exits only once every fact is written and
    /// every reclaim has run (risk R6).
    private let teardown: TeardownRunner?

    /// The teardown runs still in flight, one per dispatch. A task removes
    /// itself when its fact is durable; shutdown drains whatever remains —
    /// including runs the drain itself triggered through a widened
    /// `cancelled`, which is correct and intended.
    private var teardowns: [DispatchID: Task<Void, Never>] = [:]

    /// One waiter's claim on its own continuation. A counter and not a UUID:
    /// it is read only inside this actor, and uniqueness within one process is
    /// the whole of what it has to promise.
    private typealias Ticket = UInt64

    /// `outputRoot` is where sealed generations live — the records root, under
    /// which each dispatch has an `output/` of its own. `nil` for a registry
    /// over a store with no root, which then seals nothing and says so in the
    /// record rather than pretending a generation exists.
    ///
    /// `sealedCeiling` is `retention.sealed_bytes_total`: the most every sealed
    /// generation under that root may occupy between them. It defaults to the
    /// standing budget rather than to no bound at all, for the reason the
    /// budget itself does — absent is a machine that made no choice, never one
    /// that chose no limit.
    ///
    /// `sealedAge` is `retention.ttl_seconds`: how long a sealed generation
    /// under that root may stay there. It defaults to the standing ninety days
    /// on the same rule.
    ///
    /// `teardown` is what runs a settled dispatch's declared teardown behind
    /// the gates (ADR 027). `nil` is teardown OFF — a registry constructed
    /// without one acquires no filesystem authority merely by existing, the
    /// same rule the dispatcher's `workspaceRoot` keeps. The composition root
    /// wires the real one.
    public init(records: any DispatchRecords, owner: Epoch, outputRoot: URL? = nil,
                sealedCeiling: Int = RetentionBudget.default.sealedBytesTotal,
                sealedAge: Int = RetentionBudget.default.ttlSeconds,
                teardown: TeardownRunner? = nil) {
        self.records = records
        self.owner = owner
        self.outputRoot = outputRoot
        self.sealedCeiling = sealedCeiling
        self.sealedAge = sealedAge
        self.teardown = teardown
    }

    /// The writer's directory and its opaque lookup token are born before the
    /// command is rendered. The token file, not a caller-supplied id, is what
    /// the argv monitor resolves.
    func prepareLiveMirror(for id: DispatchID) -> URL? {
        guard let outputRoot else { return nil }
        let monitors = outputRoot.appendingPathComponent(".monitors")
        let token = MonitorDirective.token(for: id)
        do {
            try FileManager.default.createDirectory(at: monitors, withIntermediateDirectories: true)
            try id.value.write(to: monitors.appendingPathComponent(token), atomically: true,
                               encoding: .utf8)
        } catch { return nil }
        return outputRoot.appendingPathComponent(id.value).appendingPathComponent("live")
    }

    /// Write down which worker a detached record is answerable for.
    ///
    /// A passthrough, and deliberately a thin one: the fact belongs to the store
    /// and this is only how a dispatcher reaches it, exactly as the spawn
    /// registration is. It carries this process's OWNER, so the record names
    /// both the worker and who is answerable for it — a later cowork needs the
    /// pair together to know whether the worker is anybody's to adopt.
    ///
    /// Nothing is written for a run with no worker to name; see
    /// `Guardian.recordedWorker` for when that is honest.
    @discardableResult
    /// Hold an ADOPTED worker: take the live slot for it, and hold its guardian.
    ///
    /// **A live slot is what makes a worker visible to everything that counts
    /// them**, and an adopted run never passes through `authorizeLaunch` — the
    /// launch it belongs to happened in a process that has since died. So
    /// without this the registry holds a guardian for a worker that is running,
    /// reports `liveCount` zero, and a daemon draining on that count retires out
    /// from under work that had just survived one death. Measured: the drain
    /// read zero with the observer watching a live worker.
    ///
    /// The slot is given up the ordinary way, by `relinquishIfSettled` when the
    /// ending AND its evidence have arrived — the same rule every other
    /// dispatch's slot keeps, so an adopted run cannot hold the drain open past
    /// its own settlement.
    ///
    /// The ceiling is NOT ceded here, unlike a launched dispatch's: this
    /// guardian holds no `ContinuousClock` deadline to enforce, because the
    /// bound was anchored at a spawn in another process, and the observer asks
    /// the wall clock instead.
    func holdAdopted(_ guardian: Guardian, for id: DispatchID) {
        guardians[id] = guardian
        // A token nobody registers against. The launch it would have authorised
        // is over; what the slot says here is only "this process is answerable
        // for a worker that is running", which is exactly what the drain counts.
        live[id] = LaunchToken()
        admit(id)
    }

    func noteWorker(_ id: DispatchID, _ worker: RecordedWorker?,
                    deadline: Int?, declarationToken: String?) -> Durability {
        guard let worker else { return .notCommitted("no worker was witnessed at the spawn") }
        return (try? records.noteWorker(id, worker, deadline: deadline,
                                        declarationToken: declarationToken, owner: owner))
            ?? .notCommitted("the worker could not be recorded")
    }

    /// This adopted run's ceiling passed while nobody was watching it.
    ///
    /// **The same two steps the live supervisor takes, in the same order and
    /// through the same door.** The verdict is CLAIMED first and the worker
    /// stopped afterwards (ADR 018 clause 7): the worker cowork stops is killed
    /// by a signal of cowork's own, and a guardian reports that exit honestly —
    /// so an exit reaching this registry before the reason did would have the
    /// record say the worker failed, publishing cowork's own action as the
    /// worker's fault.
    ///
    /// It is a separate door only because the live supervisor sleeps out the
    /// remainder of a bound it can measure, and this bound was measured by a
    /// process that has died. What it MEANS is decided in one place, and this
    /// reaches it.
    func overranWhileNobodyWatched(_ id: DispatchID) async {
        _ = await end(id, Self.overran, causing: .timedOut)
    }

    /// Where a detached dispatch's four files go, or `nil` on a registry with
    /// no durable root.
    ///
    /// Asked of the registry for the reason `prepareLiveMirror` is: the root is
    /// the registry's, and a dispatcher holding a second copy of the same path
    /// is two spellings that eventually drift. `nil` is a registry that cannot
    /// offer a detached run anywhere to live — the caller then refuses the
    /// launch rather than writing a worker's transcript into a directory nobody
    /// chose.
    /// Where this dispatch's worker journal lives, or nothing at all.
    ///
    /// `nil` for a cowork with no durable root — an in-memory store, a test —
    /// and that is the honest answer rather than a fallback: there is nowhere
    /// a later reader could look, so a journal kept anywhere else would be
    /// bytes nobody can ever read. The channel then keeps its journal in its
    /// own directory and loses it with the run.
    ///
    /// It does NOT depend on how the worker is held. Attached, detached and
    /// per-turn channels each live somewhere different — one is temporary, one
    /// is under `detached/`, one is fresh every turn — and the journal has ONE
    /// spelling across all three, because the parent looks for it by dispatch
    /// and knows nothing about how the worker was launched.
    ///
    /// **Unsealed, because this is the WRITER'S door.** The channel seals the
    /// journal it is handed with its own token, so the launch paths below get a
    /// sealed journal by construction. Every READER has to say whose words it
    /// will believe, and does so through `sealedWith` at its own call site,
    /// against the record it is already holding.
    /// Remember one dispatch as this session's, once.
    private func admit(_ id: DispatchID) {
        guard !everAdmitted.contains(id) else { return }
        everAdmitted.append(id)
    }

    /// This caller has now been shown everything this worker has said.
    ///
    /// Called from the one renderer that carries a worker's words — so the mark
    /// and the showing cannot come apart, and a surface that renders the words
    /// without marking them is not expressible.
    public func showedTheCaller(_ id: DispatchID) {
        guard let record = try? records.record(id),
              let journal = workerJournal(of: record) else { return }
        readByCaller[id] = journal.messages().count
    }

    /// What this session's workers are waiting to tell it.
    ///
    /// A read per dispatch this session started, and no directory listing at
    /// all. Silent for a session that started none, which is the common case and
    /// costs nothing.
    public func nudge() -> WorkerNudge {
        guard !everAdmitted.isEmpty else { return WorkerNudge(rows: []) }
        var rows: [WorkerNudge.Row] = []
        for id in everAdmitted {
            guard let record = try? records.record(id),
                  let journal = workerJournal(of: record) else { continue }
            let said = journal.messages().count
            let unread = max(0, said - (readByCaller[id] ?? 0))
            // A question is only outstanding while there is a worker left to
            // answer. The journal outlives the run, so a terminal dispatch still
            // has its question in it, and sending a caller to answer a worker
            // that has gone is sending them to a refusal.
            let asking = !record.state.isTerminal && journal.pending != nil
            guard unread > 0 || asking else { continue }
            rows.append(WorkerNudge.Row(id: id, unread: unread, asking: asking))
        }
        return WorkerNudge(rows: rows)
    }

    func workerJournal(for id: DispatchID) -> WorkerJournal? {
        outputRoot.map { WorkerJournal.of(id, under: $0) }
    }

    /// The same journal, reading only what THIS dispatch's worker wrote.
    ///
    /// The token comes off the record because that is where cowork keeps it for
    /// every run, attached and detached alike. A record that names none — one
    /// written before the token was stored, or a run that never got a channel —
    /// gives a journal that cannot tell one writer from another, which is what
    /// those runs always had.
    private func workerJournal(of record: DispatchRecord) -> WorkerJournal? {
        workerJournal(for: record.id)?.sealed(with: record.declarationToken)
    }

    func detachedSinks(for id: DispatchID, carryingATask task: Bool) -> DetachedSinks? {
        outputRoot.map { DetachedSinks.of(id, under: $0, task: task) }
    }

    private func removeLiveArtifacts(for id: DispatchID) {
        guard let outputRoot else { return }
        try? FileManager.default.removeItem(at: outputRoot.appendingPathComponent(id.value)
            .appendingPathComponent("live"))
        try? FileManager.default.removeItem(at: outputRoot.appendingPathComponent(".monitors")
            .appendingPathComponent(MonitorDirective.token(for: id)))
    }

    /// How a configured value enters a fingerprint: committed to, never copied.
    ///
    /// Asked of the registry rather than minted where it is used, so one root
    /// has one key however many dispatches ask for it — two keys over one root
    /// would make two dispatches' commitments incomparable, and every follow-up
    /// between them would be refused for a rotation that never happened.
    func continuationCommitment() -> ContinuationCommitment {
        if let commitment { return commitment }
        let minted = ContinuationCommitment.minted(under: outputRoot)
        commitment = minted
        return minted
    }

    /// Write a dispatch down before anything is spawned, and answer with the
    /// identifier callers will name it by.
    ///
    /// Throws rather than returning when nothing was installed. An identifier
    /// published on the strength of a write that did not happen is a dispatch
    /// the caller can ask about and cowork has no record of (ADR 016 clause 10).
    @discardableResult
    public func admit(_ record: DispatchRecord) throws -> DispatchID {
        try admit(record, mintingWith: { DispatchID() })
    }

    /// The same admission, saying how to mint a REPLACEMENT identifier.
    ///
    /// The store reserves a name with exclusive creation and refuses one that is
    /// taken, which is the right half of ADR 021 clause 3 — an existing
    /// directory is never adopted, because adopting one would hand a live
    /// dispatch's record to a second dispatch. The other half is here: **a
    /// collision retries with another ID**. The caller asked for a dispatch, and
    /// a name cowork minted for itself colliding is cowork's problem rather than
    /// theirs, so it is not a fault to hand back.
    ///
    /// BOUNDED, and that is not caution for its own sake. A full-strength random
    /// identifier colliding is astronomical; a store answering "taken" to
    /// everything is a store that is broken, and retrying THAT for ever would
    /// wedge this actor and every caller queued behind it. After `attempts` the
    /// store's own refusal is what the caller gets — the true statement, and the
    /// one the store made in the first place.
    @discardableResult
    public func admit(_ record: DispatchRecord,
                      mintingWith mint: @Sendable () -> DispatchID) throws -> DispatchID {
        guard !stopping else {
            // Refused rather than accepted into a registry that is leaving.
            // Shutdown has already taken its snapshot, so a dispatch written
            // down now is one nothing will claim and nothing will command —
            // and its worker would outlive the process that promised to hold
            // it.
            throw Refusal.shuttingDown(record.id)
        }
        let attempts = 5
        var attempting = record
        for remaining in stride(from: attempts - 1, through: 0, by: -1) {
            do {
                let durability = try records.write(attempting, owner: owner)
                if case let .notCommitted(because) = durability {
                    throw DispatchRecordFault.cannotWrite(because)
                }
                return attempting.id
            } catch DispatchRecordRefusal.identifierAlreadyUsed where remaining > 0 {
                // The ONLY refusal that is retried. Every other one is a fact
                // about this dispatch that another name would not change, and
                // re-minting past it would turn a refusal into a silent retry
                // of something that is going to fail again.
                attempting = record.identified(as: mint())
            }
        }
        // Unreachable while `attempts` is positive: the last pass has
        // `remaining == 0`, so its refusal is rethrown rather than caught.
        throw DispatchRecordRefusal.identifierAlreadyUsed(attempting.id)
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

    /// What claiming a standing carrier for one dispatch came to.
    ///
    /// A refusal carries its reason because the dispatch ends on it: "cowork
    /// could not do its part" is worthless without saying which part.
    public enum StandingClaim: Equatable, Sendable {
        case claimed(StandingEvidence.Claim)
        case refused(String)
    }

    /// What claiming an MCP config for one dispatch came to. A refusal carries
    /// its reason because the dispatch ends on it: a worker launched without the
    /// tool servers its caller asked for would be working with tools nobody
    /// chose, and silently fewer than were named.
    public enum ToolServerConfigClaim: Equatable, Sendable {
        case claimed(path: String)
        case refused(String)
    }

    /// Claim this dispatch's standing carrier under the records root, and write
    /// the caller's prose into it verbatim.
    ///
    /// It happens HERE rather than in the dispatcher because the carrier's life
    /// is the dispatch's, and this actor is what owns endings: whoever writes
    /// the file has to be the same thing that later takes it away, or a
    /// settlement would be reaching into somebody else's resource.
    ///
    /// **Under `<records>/<id>/`, and nowhere a caller named.** The dispatch's
    /// own directory already exists — `admit` reserved it — so the carrier lands
    /// beside the record, outside every repository, and nothing is ever written
    /// into the user's tree.
    public func claimStanding(_ id: DispatchID, prose: String) -> StandingClaim {
        guard let outputRoot else {
            return .refused("""
                this station keeps no records root, so there is nowhere cowork owns to put \
                standing prose — and the one place it may never go is the caller's own tree
                """)
        }
        switch StandingCarrier.claiming(prose,
                                        under: outputRoot.appendingPathComponent(id.value)) {
        case let .claimed(carrier):
            carriers[id] = carrier
            return .claimed(StandingEvidence.Claim(path: carrier.path,
                                                   identity: carrier.identity))
        case let .refused(because):
            return .refused(because)
        }
    }

    /// Claim this dispatch's MCP config file under the records root and write
    /// the named servers into it.
    ///
    /// Here rather than in the dispatcher for the reason `claimStanding` is
    /// here: the file's life is the dispatch's, and this actor owns endings —
    /// whoever writes the file has to be the same thing that later takes it
    /// away, or a settlement would be reaching into somebody else's resource.
    ///
    /// The claimed PATH comes back rather than the file, because the path is
    /// all a launch needs: it is substituted into the row's `mcp_args` and
    /// nothing else about the file is any of the dispatcher's business.
    public func claimToolServerConfig(
        _ id: DispatchID, servers: [(name: String, server: ToolServer)]
    ) -> ToolServerConfigClaim {
        guard let outputRoot else {
            return .refused("""
                this station keeps no records root, so there is nowhere cowork owns to put \
                an MCP config — and the one place it may never go is the caller's own tree
                """)
        }
        // ONE FILE PER DISPATCH, not one per launch. A `resume-per-turn`
        // conversation launches the row again on every turn and each of those
        // needs the same path; claiming a second time would meet its own
        // `O_EXCL` and fail a turn over a file that is already exactly right.
        if let held = toolServerConfigs[id] { return .claimed(path: held.path) }
        switch ToolServerConfig.claiming(servers,
                                         under: outputRoot.appendingPathComponent(id.value)) {
        case let .claimed(file):
            toolServerConfigs[id] = file
            return .claimed(path: file.path)
        case let .refused(because):
            return .refused(because)
        }
    }

    /// Take this dispatch's MCP config away, if it has one.
    ///
    /// Unrecorded, unlike the standing carrier's cleanup, and deliberately: this
    /// file's location is cowork's own per-dispatch directory rather than
    /// anywhere a row could name, so no later dispatch can read one left behind
    /// and no station has to identify one to remove it safely. The removal is
    /// tidiness; the standing carrier's is a correctness claim, and only the
    /// second earns durable evidence.
    /// The servers file a FILE-READING harness looks for, written into the
    /// worker's own (provisioned) directory. Held in the same place as the
    /// flag-route file, because a row loads servers one way or the other and a
    /// dispatch has one file; released at settlement by the same call.
    public func claimToolServerFile(
        _ id: DispatchID, servers: [(name: String, server: ToolServer)],
        as format: ToolServerFileFormat, at path: String, in workspace: URL
    ) -> ToolServerConfigClaim {
        if let held = toolServerConfigs[id] { return .claimed(path: held.path) }
        switch ToolServerConfig.claiming(servers, as: format, at: path, in: workspace) {
        case let .claimed(file):
            toolServerConfigs[id] = file
            return .claimed(path: file.path)
        case let .refused(because):
            return .refused(because)
        }
    }

    func releaseToolServerConfig(_ id: DispatchID) {
        _ = toolServerConfigs.removeValue(forKey: id)?.relinquish()
    }

    /// Write down what cowork did about this dispatch's standing prose.
    ///
    /// Returned rather than swallowed because the caller acts on it: a carrier
    /// on disk whose claim nobody recorded is an orphan no later station can
    /// identify, and identifying it is the whole of what stops a dead
    /// dispatch's rules being inherited as somebody's own.
    @discardableResult
    public func noteStanding(_ id: DispatchID, _ standing: StandingEvidence) -> Durability {
        do {
            return try records.noteStanding(id, standing, owner: owner)
        } catch {
            return .notCommitted("\(error)")
        }
    }

    /// Give up this dispatch's carrier, if it has one, and let go of the
    /// descriptor that held it.
    ///
    /// Used by the one path that has to take a carrier away without settling —
    /// a dispatch whose launch failed before it ever ran. Every other carrier
    /// goes at settlement, where the outcome is recorded.
    func abandonStanding(_ id: DispatchID) {
        _ = carriers.removeValue(forKey: id)?.relinquish()
        releaseToolServerConfig(id)
    }

    /// Take this dispatch's carrier away now, wherever it is in its life, and
    /// record what that came to.
    ///
    /// For the paths that end a dispatch WITHOUT ever settling it: an ending
    /// that won before the launch was authorised, or an authorisation nothing
    /// could write down. Prose left on disk by one of those is the same orphan
    /// a crash leaves, and this process is still here to prevent it.
    func settleStanding(_ id: DispatchID) {
        releaseToolServerConfig(id)
        guard let carrier = carriers.removeValue(forKey: id) else { return }
        let outcome = carrier.relinquish()
        guard let current = try? records.record(id), let standing = current.standing else { return }
        _ = try? records.noteStanding(id, standing.cleanedUp(outcome), owner: owner)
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
                say(.workerSpawned(dispatch: id))
                return .`continue`(generation, durability: .committed)
            case let .installedButNotFlushed(generation, _):
                // A worker exists and every reader can see that it does. The
                // uncertainty is only whether the record survives a power cut,
                // and containing a live worker over that would throw away work
                // that is going perfectly well (ADR 018 clause 17).
                say(.workerSpawned(dispatch: id))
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
    /// How many dispatches this session is still holding — exactly the set
    /// `shutdown` would end.
    ///
    /// It exists for one rule: a daemon may not leave while any dispatch is
    /// live. Read off `live` rather than counted a second way, so "nothing dies
    /// if this process exits now" and "this number is zero" cannot come apart.
    public var liveCount: Int { live.count }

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

    /// Hold the relay carrying out this dispatch's one request.
    ///
    /// The registry decides an ending; the relay performs the receive that
    /// produces the evidence for it. Without this the two halves sit in
    /// different objects that cannot reach each other, and a deadline would be
    /// a record change nothing acted on — a dispatch reported `timed_out` with
    /// its receive still running.
    func attach(_ relay: EndpointRelay, to id: DispatchID) {
        relays[id] = relay
    }

    /// The relay reports what its one request came to.
    ///
    /// An observation and never a decision (ADR 018 clause 4). What a response
    /// MEANS is settled by the claim, against whatever else has already been
    /// committed — a completion that lands after a cancellation loses to it.
    ///
    /// **The evidence is settled on a LOST claim as well as a won one**, and
    /// that is the whole of the round-three watchpoint. A cancellation deliberately
    /// leaves the capture path open and the evidence to the receive, so a relay
    /// that returned here on losing would leave the transcript that arrived a
    /// moment later on the floor and the record settling as though nothing had.
    func observed(_ id: DispatchID, endpoint outcome: EndpointRelay.Outcome) {
        relays[id] = nil
        _ = claim(id, outcome.verdict)
        settleEvidence(id, output: outcome.output,
                       // `unchecked`, and it is exactly right rather than a
                       // shrug: there is no local process to contain, so
                       // nothing was established and the record says nothing
                       // was established.
                       containment: .unchecked, sawEOF: outcome.sawEOF,
                       captured: outcome.captured,
                       usage: outcome.usage)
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
        if let relay = relays.removeValue(forKey: id) {
            await carryOut(with: relay, for: id)
            return
        }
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
        // Which ending a cancellation commits depends on the worker kind it is
        // stopping, because the strength names that kind's evidence channel and
        // there is no exit code anywhere in an HTTP reply.
        guard relays[id] == nil else { return stopWaiting(on: id, Self.relayCancelled) }
        return await end(id, Self.cancelled, causing: .cancelled)
    }

    /// Stop WAITING on an endpoint dispatch: claim the ending, and touch
    /// nothing else.
    ///
    /// **Claiming the ending and closing the evidence path are two things**,
    /// and this is the place three rounds of review said would be got wrong.
    /// Nothing here cancels the receive and nothing here settles: a response
    /// still on its way is retained beneath the ending that stood, it cannot
    /// promote itself over it, and the generation seals when the receive
    /// settles rather than when the winner was chosen. Get it the other way
    /// round and the failure is silent — an ending that is correct, over a
    /// transcript missing the bytes that arrived a moment later.
    ///
    /// It also means what it says: cowork stopped waiting. It is never a claim
    /// that the provider stopped generating, billing or logging, which is why
    /// the ending carries `endpoint.remote_outcome=unknown` and why the receive
    /// is left to reach its own end under the ceiling that already bounds it.
    private func stopWaiting(on id: DispatchID, _ verdict: Verdict) -> Claim {
        claim(id, verdict)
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
    /// and expire later against an ending that has long since stood.
    ///
    /// **Nor for a dispatch that has no ceiling.** A row declaring no
    /// `timeout_seconds` is asking for a worker that runs as long as its work
    /// takes, so there is nothing to wait out and no task is started. That also
    /// keeps `isSupervising` honest: it answers whether cowork is waiting out
    /// THIS dispatch's ceiling, and a task parked on a bound nobody chose would
    /// make it say yes about a limit that does not exist.
    ///
    /// The task holds this registry weakly, so a waiting ceiling never keeps
    /// alive the thing it is waiting for.
    public func beginSupervisingDeadline(of id: DispatchID, within bound: ExecutionBound) {
        guard live[id] != nil, bound.total != nil else { return }
        supervisors[id] = Task { [weak self] in
            guard let self else { return }
            await self.superviseDeadline(of: id, within: bound)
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
    public func superviseDeadline(of id: DispatchID, within bound: ExecutionBound) async {
        // Nothing to enforce is nothing to wait for. Reached directly as well
        // as through `beginSupervisingDeadline`, so the guard belongs on both
        // sides: a caller that waited out an absent bound would be sleeping
        // against a clock nobody set.
        guard let ceiling = bound.total else { return }
        // An endpoint dispatch has no worker to ask how much of its ceiling is
        // left, and no exit that could have beaten the clock. What it has is
        // one receive, running under this bound from the moment the request
        // went out.
        if relays[id] != nil {
            await superviseRelayDeadline(of: id, within: ceiling)
            return
        }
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

    /// Wait out an endpoint dispatch's ceiling, and decide what reaching it
    /// means.
    ///
    /// The ceiling is whatever the dispatch was given, and today that is never
    /// one: `timeout_seconds` is a `[cli.<name>]` key and the provider table is
    /// closed to four names on purpose, so an endpoint dispatch declares no
    /// ceiling and this is never reached for one. It stays bound-driven rather
    /// than deleted because the mechanism is right — if a provider ever gains a
    /// ceiling key, this is what enforces it, and nothing here has to be
    /// rediscovered.
    ///
    /// Unlike a cancellation this DOES stop the receive, and the difference is
    /// not an inconsistency: a cancellation says cowork stopped waiting and
    /// leaves the answer its own time to arrive, while the ceiling is the bound
    /// on how long a receive may run at all. Stopping it still does not close
    /// the capture path — whatever arrived is carried out as this ending's
    /// evidence, and the generation seals once the receive has settled.
    private func superviseRelayDeadline(of id: DispatchID, within ceiling: Duration) async {
        try? await Task.sleep(for: ceiling)
        guard !Task.isCancelled else { return }
        // Re-read on the way out of the sleep rather than captured on the way
        // in: a ceiling is long enough for the dispatch to have ended and its
        // relay to have been given up, and one holding a relay for that long
        // would be a receive nothing could release.
        guard let relay = relays[id] else { return }
        guard case .won = claim(id, Self.relayOverran) else { return }
        relays[id] = nil
        await carryOut(with: relay, for: id)
    }

    /// A guardian reports how its worker ended.
    ///
    /// An observation and never a decision (ADR 018 clause 4). What an exit
    /// MEANS is settled here, against whatever else has already been committed:
    /// an exit produced by cowork's own signal arrives at a record that was
    /// decided before the signal was sent, and loses to it.
    public func observed(_ id: DispatchID, exit: ExitStatus) async {
        // A TURN ending is not a dispatch ending (ADR 018 clause 2), and for a
        // process-per-turn conversation the two arrive through the same door:
        // every turn is a process, and every process exits. Asked first, so a
        // turn boundary is never published as the conversation's own outcome —
        // which would settle the record, seal a generation and release every
        // waiter after turn one of three.
        if await concludedATurn(id, exit: exit) { return }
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
        // The row's verdict rule was frozen on the guardian at launch. Its
        // stream result was parsed there from the frozen raw capture, before
        // the status transcript could drop bytes; an `exit_code` row therefore
        // reaches this seam with no parser opened and no new observation.
        let rule = guardian?.verdictRule ?? .exitCode
        let stream = final?.streamResult
        let verdict = Self.verdict(of: run, declaring: final?.declaration ?? .none,
                                   streamResult: stream, under: rule,
                                   delivered: final?.delivery)
        guard case .won = claim(id, verdict) else {
            // Somebody else's ending stands, and whoever claimed it settles its
            // own evidence from this same guardian. Settling here as well would
            // be a second settlement written over the first, and the waiters it
            // released have already gone.
            return
        }
        // The answer surface and the continuation handle are derived from the
        // same verified object the verdict used, never by inventing a reply.
        let field = (try? records.record(id))?.continuation?.field
        let captured = await guardian?.captured
        settleEvidence(id,
                       output: Self.retainedOutput(of: run, streamResult: stream,
                                                   output: guardian?.outputKind ?? .raw,
                                                   continuationField: field),
                       containment: final?.containment ?? .unchecked,
                       sawEOF: final?.sawEOF ?? .unknown,
                       captured: captured,
                       // What the CAPTURE saw go past, which is a different
                       // observation from what the transcript kept — and the
                       // only one that survives a worker printing its handle
                       // once and then a megabyte of progress.
                       continuationHandle: captured?.standardOutput.continuationHandle,
                       // CLI has no usage channel cowork may read. Scavenging
                       // a `usage` object out of whatever the worker printed
                       // would be inventing a fact from agent-shaped text.
                       usage: UsageEvidence(source: .cliUsageNotSupported),
                       // WHAT THE WORKER REPORTED PRODUCING, off the same
                       // verified statement the verdict was reached from —
                       // never scraped out of the transcript. A refused or
                       // absent statement reports nothing, which is the only
                       // honest answer: cowork cannot act on a statement it
                       // could not attribute, and it must not invent a list
                       // out of one either.
                       deliverables: Self.reported(final?.declaration ?? .none))
    }

    /// What a worker reported producing, or nothing.
    ///
    /// Nothing for `.none` and for `.refused` alike, and the two are the same
    /// answer HERE while staying different everywhere else: the refusal reaches
    /// the diagnostics through `verdict(of:declaring:)`, so a contested channel
    /// is still on the record — but a statement cowork could not attribute is
    /// not one it may quote a deliverable out of (ADR 026 clause 9).
    private static func reported(_ declared: DeclarationChannel.Read)
        -> [WorkerDeclaration.Deliverable] {
        guard case let .declared(statement) = declared else { return [] }
        return statement.deliverables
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

    /// A request is on the wire that cowork could not write down.
    ///
    /// The ending is claimed BEFORE anything else, exactly as
    /// `observedLaunchFailure` claims one for a spawn nothing could account
    /// for: whatever the receive goes on to produce must not be publishable as
    /// this dispatch's own outcome. Its bytes are still settled beneath that
    /// ending, because a task that demonstrably travelled is a fact, and the
    /// answer to it is the only evidence of what it cost.
    func abandonRelay(_ id: DispatchID, because reason: String) async {
        let relay = relays.removeValue(forKey: id)
        _ = claim(id, Verdict(state: .failed,
                              diagnostics: ["launch.failed", "reason=\(reason)"],
                              strength: .finishReasonOnly))
        guard let relay else {
            settleWithoutAWorker(id)
            return
        }
        await carryOut(with: relay, for: id)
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
        // The conversations go with them, and for the same reason: every
        // dispatch this registry holds is about to be ended outright, so no
        // bound here has anything left to enforce and no turn is going to be
        // taken. One left polling would outlive the drain it was meant to
        // protect.
        for session in sessions.values { session.cancel() }
        sessions.removeAll()
        var commanding: [(id: DispatchID, guardian: Guardian)] = []
        var stopping: [(id: DispatchID, relay: EndpointRelay)] = []
        for id in live.keys {
            // An endpoint dispatch is abandoned in its own words: there is no
            // exit code to have read, and what the provider does next is
            // exactly what cowork leaving cannot establish.
            let leaving = relays[id] != nil ? Self.relayAbandoned : Self.abandoned
            guard case .won = claim(id, leaving) else { continue }
            if let relay = relays.removeValue(forKey: id) {
                // Stopped and settled outside this turn, like a guardian: the
                // process is going, so the receive must end here — but the
                // bytes it already holds are still this dispatch's transcript.
                stopping.append((id, relay))
                continue
            }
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
            for stopped in stopping {
                group.addTask {
                    await self.carryOut(with: stopped.relay, for: stopped.id)
                }
            }
        }

        // The tracked teardowns, AFTER the drain group on purpose: the drain
        // claims, settles, and the committed settle triggers — a widened
        // `cancelled` tearing down during the drain is correct and intended.
        // Main exits only once every fact is written and every reclaim has
        // run; leaving earlier would lose a fact, and possibly a half-run
        // reclaim, with the process (risk R6). Re-read each turn of the loop,
        // because a run awaited here may have been spawned by the drain above
        // and removes itself as it settles.
        while let (id, pending) = teardowns.first {
            await pending.value
            teardowns.removeValue(forKey: id)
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
                sayIfABoundRanOut(id, verdict)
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
                sayIfABoundRanOut(id, verdict)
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

    /// A bound running out, said out loud — and ONLY from the ending that
    /// actually stood.
    ///
    /// `claim` is the single funnel every ending goes through, which is what
    /// makes one call site here enough: the ceiling, the three session bounds
    /// and the endpoint deadline all reach a caller as a `timed_out` verdict
    /// claimed here. Emitting at each of those sites instead would be five
    /// places for the next bound to be added and forgotten.
    ///
    /// A LOST claim says nothing. Another ending won, and the bound this call
    /// measured did not decide anything.
    private func sayIfABoundRanOut(_ id: DispatchID, _ verdict: Verdict) {
        guard case let .timedOut(limit, _) = verdict.cause else { return }
        say(.boundExpired(dispatch: id, limit: limit))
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
                               containment: Containment, sawEOF: SawEOF,
                               captured: CapturedOutput? = nil,
                               continuationHandle: String? = nil,
                               usage: UsageEvidence? = nil,
                               /// WHAT THE WORKER REPORTED PRODUCING, off the
                               /// statement it wrote through the declaration
                               /// channel. It rides this install rather than a
                               /// write of its own for the handle's reason: it
                               /// is evidence about a run that has ended,
                               /// established at the same moment as everything
                               /// else here. Empty for every dispatch whose
                               /// worker reported nothing.
                               deliverables: [WorkerDeclaration.Deliverable] = []) {
        defer {
            removeLiveArtifacts(for: id)
            relinquishIfSettled(id)
            release(id)
        }
        do {
            guard let current = try records.record(id) else { return }
            guard current.settlement == .pending else { return }
            // The seal, BEFORE the evidence and AFTER the ending. The ending is
            // already committed and already readable from another process by
            // the time anything here runs, which is what keeps a storage
            // failure from deciding whether or when a caller learns
            // `succeeded` (round 5, finding 8). What a failed seal may change
            // is this and only this.
            seal(id, captured, whileCapture: current.capture)
            // RE-READ, and this is not caution. Sealing installs a record of
            // its own, so the generation `current` was holding is stale the
            // moment it succeeds — and `settleEvidence` refuses a stale
            // generation by design, which would leave every sealed dispatch
            // reporting a settlement fault and no transcript at all.
            let expecting = (try? records.record(id))?.generation ?? current.generation
            let durability = try records.settleEvidence(
                id, expecting: expecting, output: output,
                containment: containment, sawEOF: sawEOF, owner: owner,
                usage: usage, continuationHandle: continuationHandle,
                deliverables: deliverables)
            switch durability {
            case .committed:
                // The dispatch is genuinely over: the ending is committed and
                // the evidence for it is written down. Said here rather than at
                // the claim because a record whose verdict has won and whose
                // transcript has not arrived is not finished with — it is the
                // state `wait` deliberately does not return on.
                say(.workerReaped(dispatch: id, state: current.state))
                // The teardown trigger, and ONLY here: the gate reads the
                // durability of the install this call just made, so an
                // evidence write the device never promised — one a power cut
                // un-writes — authorises no delete (ADR 027 clause 9).
                triggerTeardown(for: current, containment: containment)
            case .installedButNotFlushed:
                // Visible and unproven: not a settlement fault, and not a
                // committed settle either — the directory is held. Every reader
                // can see the evidence, so it is said: what is uncertain is
                // whether it survives a power cut, not whether it happened.
                say(.workerReaped(dispatch: id, state: current.state))
            case let .notCommitted(because):
                noteSettlementFault(id, because: because)
            }
        } catch {
            noteSettlementFault(id, because: "\(error)")
        }
    }

    /// Spawn the tracked teardown for a dispatch whose evidence just
    /// COMMITTED, where every gate passes (ADR 027 clauses 4, 5 and 9):
    ///
    /// ```
    ///   runner held                    nil is teardown off
    ///   provisioned AND declared       opt-in, and only cowork's directory
    ///   ending in the recorded set     clause 4's total answer
    ///   containment clean              fault AND unchecked both suppress
    /// ```
    ///
    /// A gate that holds spawns nothing and writes nothing — nothing
    /// happened, and a fact would say otherwise. The record handed on is the
    /// pre-install read: everything the runner touches is birth-frozen.
//: @use-case:dispatch.workspace.teardown_uses_the_recorded_terminal_state_policy
    private func triggerTeardown(for record: DispatchRecord, containment: Containment) {
        guard let teardown,
              record.provisioned,
              let declaration = record.teardown,
              declaration.endings.contains(record.state),
              containment == .clean else { return }
        let id = record.id
        // Stage zero, RECORDED BEFORE ANYTHING RUNS, and synchronously — the
        // reclaim protocol's own rule that nothing is authority except a
        // fsynced record, applied to teardown's own beginning. `settleEvidence`
        // releases the waiters as it returns, so without this a caller's
        // ordinary `wait` -> `status` read the whole hook's life as
        // `decided-not-run`, which MEANS it will not be run; the directory then
        // vanished under a caller who had been told exactly the opposite.
        //
        // Nothing suspends between here and the write, so no reader can catch
        // the gap. A write that fails is a fault said out loud and NOTHING is
        // started: the record could not be made to say what was about to
        // happen, and a delete no record explains is the one thing this
        // ordering exists to prevent.
        do {
            _ = try records.noteTeardown(id, TeardownFact(hook: nil, reclaim: nil),
                                         owner: owner)
        } catch {
            FileHandle.standardError.write(Data(
                ("cowork: teardown for \(id.value) was not started because the record could "
                    + "not say it had begun: \(error)\n").utf8))
            return
        }
        teardowns[id] = Task {
            let fact = await teardown.tearDown(record)
            do {
                _ = try self.records.noteTeardown(id, fact, owner: self.owner)
            } catch {
                // A settlement-style fault, said where an operator can find
                // it rather than swallowed: the reclaim happened and the
                // record cannot say so.
                FileHandle.standardError.write(Data(
                    ("cowork: the teardown fact for \(id.value) could not be recorded: "
                        + "\(error)\n").utf8))
            }
            self.teardowns.removeValue(forKey: id)
        }
    }

    /// Write the frozen rings out as one immutable generation, and record where
    /// that got to.
    ///
    /// Only for a capture that is still `active`: a dispatch that was never
    /// given its rings already says `disabled` and has nothing to seal, and one
    /// that has already sealed is immutable by construction.
    ///
    /// The answer is written down either way. A generation that could not be
    /// stored is `unavailable(seal_failed)`, which is a different fact from an
    /// owner that was lost and from a generation somebody removed — and a
    /// caller acts on each of them differently.
    ///
    /// The sealed ceiling AND the age are enforced inside this call — a seal is
    /// one of the two moments the sweep runs — so a generation this seal takes
    /// past the bound may be reclaimed before the call returns, including,
    /// where one dispatch is larger than the whole ceiling, the generation just
    /// written. No record is rewritten for either rule: each goes on naming the
    /// generation it sealed, and `output` answers `purged` for a generation
    /// whose file it cannot find. That is what keeps both rules' reach to the
    /// transcript alone.
    private func seal(_ id: DispatchID, _ captured: CapturedOutput?,
                      whileCapture capture: CaptureState?) {
        guard case .active = capture, let captured, let outputRoot else { return }
        let state = OutputGeneration.seal(captured, of: id, under: outputRoot,
                                          ceiling: sealedCeiling, age: sealedAge)
        // A capture state nobody could write down leaves the record saying
        // `active` past its ending, which the next process's reconciler reads
        // as an owner that never sealed — the truthful answer for a record
        // whose seal cowork cannot account for.
        _ = try? records.settleCapture(id, state, owner: owner)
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
    /// `nil` means this wait has no record to hand back, and NOTHING about why.
    /// Nobody minted the identifier and the bytes are on disk unreadable both
    /// arrive here as the same empty hand, because waiting is not the act that
    /// can tell them apart — the deciding read is the reader's, and it makes it
    /// for itself. A caller that treats this `nil` as "no such dispatch" is
    /// naming the one it happened to think of, and will tell whoever asked
    /// about a damaged record that their work never existed.
    ///
    /// **Four clauses. Three came from running the live-session design (v8);
    /// the fourth came from a child worker that can stop and ask.**
    ///
    /// ```
    ///   already terminal        → return AT ONCE. nothing will ever change.
    ///   reaches awaiting_input  → return. it is the caller's turn.
    ///   ALREADY awaiting_input  → WAIT. the state can still change, and a
    ///                             caller who already holds the turn is asking
    ///                             what happens NEXT — the next turn, or a bound.
    ///   a question outstanding  → return AT ONCE, whether the worker asked
    ///                             during this call or before it started.
    /// ```
    ///
    /// The first two are this guard and the supervisor's release; the third is
    /// what the guard deliberately does NOT cover.
    ///
    /// **The fourth is not shaped like the third, and that is why it is safe.**
    /// A worker that called `ask_parent` is `running` — it holds its process and
    /// its context — so nothing in the first three notices, and a wait would
    /// sleep until its ceiling ran out on work that was never going to move.
    /// It returns AT ONCE where the third deliberately waits, because the two
    /// callers have learned different things: one reached `awaiting_input` by
    /// its own act and is asking what happens next, and the other did nothing at
    /// all to cause its worker to ask. Making the second wait would be the
    /// deadlock with one extra step. See `askedOfTheCaller(_:in:)` and
    /// `watchForQuestions`. v7 said only that `wait`
    /// returns when the dispatch can make no further progress without the
    /// caller, and that was half a rule: a call that BEGINS in
    /// `awaiting_input` would answer instantly with the state it was handed,
    /// spinning a caller who asked a reasonable question and making two of the
    /// three session bounds unobservable through the only tool that can see
    /// them.
    ///
    /// A one-shot dispatch is untouched by all three: it never enters
    /// `awaiting_input`, so its `wait` is the shipped one exactly.
//: @use-case:dispatch.observe.a_caller_can_wait_for_an_ending_and_giving_up_stops_nothing
    public func wait(_ id: DispatchID, for limit: Duration) async -> DispatchRecord? {
        await held(id, for: limit).record
    }

    /// What one `wait` came back with, and what the CALL itself established.
    ///
    /// The record alone cannot say why a wait returned. A live dispatch on the
    /// other side of one may mean the ceiling ran out, or may mean the session
    /// guard released a worker that wants a caller — the same state, two
    /// different things learned. Only the call knows which, and a caller that
    /// waits twice is owed the difference: emitting a byte-identical reply the
    /// second time would be cowork failing to use a fact it had just acquired.
    ///
    /// Cowork still does not decide when to give up, because it has no basis to.
    /// What it will not do is present a repeat as though nothing had happened.
    public struct Held: Sendable {
        /// The dispatch as the store holds it now, or `nil` for one this call
        /// came away without — which is not the same as one nobody minted, and
        /// must not be read as it. See `wait(_:for:)`: the reader decides.
        public let record: DispatchRecord?
        /// The limit that elapsed whole, without this dispatch settling, and
        /// how many waits on it have now done so — `nil` when something other
        /// than the ceiling released this call.
        public let expiry: DispatchStatus.WaitExpiry?
    }

    public func held(_ id: DispatchID, for limit: Duration) async -> Held {
        guard let current = try? records.record(id) else { return Held(record: nil, expiry: nil) }
        guard !isFinished(current) else { return Held(record: current, expiry: nil) }
        // THE FOURTH CLAUSE, and the reason it is not shaped like the third.
        //
        // A dispatch whose worker has stopped on a question can make no further
        // progress without THIS caller, which is the sentence `wait` keeps —
        // and the state is still `running`, so nothing else here would notice.
        // Sleeping on it is the deadlock: the child waits for the parent, the
        // parent waits for the child, and the only thing that ends it is this
        // call's own ceiling running out on work that was never going to move.
        //
        // It returns AT ONCE, where a call that BEGINS in `awaiting_input`
        // deliberately waits. The difference is what the caller has already
        // learned: it reached `awaiting_input` by its own act — it replied, or a
        // previous wait told it — so a wait beginning there is asking what
        // happens next. Nothing a caller did caused its worker to ask, so a wait
        // beginning on an outstanding question has learned nothing yet, and
        // making it wait would be the deadlock with one extra step. The reply
        // carries the question, its number and how to answer it.
        if askedOfTheCaller(id, in: current) != nil {
            return Held(record: current, expiry: nil)
        }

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
        //
        // **AND THE CALLER MAY LEAVE.** A client that abandons the request this
        // wait is answering used to leave cowork holding the wait until its own
        // limit ran out — nothing lost, because a wait touches nothing, but a
        // slot occupied for a reader that will never read it. The cancellation
        // handler gives the waiter back the moment its caller has gone, and it
        // does so by exactly the route the timeout uses: remove this ONE
        // continuation and resume it. Nothing is written, no ending is
        // invented, and no other waiter is disturbed.
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                // Already gone before the registration, which the handler below
                // cannot catch: it runs on this actor and this body is running
                // on it now, so an `abandon` it enqueued could not have
                // interleaved. Answering here rather than registering is what
                // keeps that case from waiting out the whole limit.
                guard !Task.isCancelled else { return continuation.resume() }
                waiting[id, default: [:]][ticket] = continuation
            }
        } onCancel: {
            // An ordinary turn on this actor, for the reason the expiry gives:
            // a release running concurrently with a settlement would be two
            // claims on one continuation, and resuming one twice traps.
            Task { await self.abandon(ticket, of: id) }
        }
        expiry.cancel()
        // Whether this call's OWN ceiling is what released it, taken from the
        // one place that knows and cleared as it is read, so a ticket number
        // reused later cannot inherit an answer.
        let ownLimitElapsed = ranOut.remove(ticket) != nil
        // Re-read rather than carrying a record through the resume. Whoever
        // released this waiter wrote something, and the timeout wrote nothing
        // at all — only the store knows which, and only now.
        return Held(record: try? records.record(id),
                    expiry: ownLimitElapsed
                        ? DispatchStatus.WaitExpiry(limit: limit,
                                                    count: waitsRunOut[id] ?? 1)
                        : nil)
    }

    /// What cowork holds about this dispatch. A read and nothing more: nothing
    /// is decided on how fresh it was.
    public func record(_ id: DispatchID) throws -> DispatchRecord? {
        try records.record(id)
    }

    // MARK: The live session

    /// What a caller is told when a reply is ADMITTED.
    ///
    /// Admission and never delivery. Completing the pipe write would still not
    /// prove the worker read or parsed anything — it proves bytes reached a
    /// buffer — while making `reply` block on a worker that stopped reading,
    /// which is the failure the asynchronous writer exists to avoid. A stronger
    /// word would buy identical uncertainty.
    public struct Admission: Equatable, Sendable {
        /// Which conversation this answers. The state check alone cannot say:
        /// a delayed reply can arrive after another caller completed a whole
        /// turn and the session returned to `awaiting_input`.
        public let inResponseTo: Int
        /// The turn this reply became, so the next call can name it.
        public let turnID: Int
    }

    /// Watch this session: its turns, its declarations and its three bounds.
    ///
    /// Its own supervisor beside the ceiling's, rather than folded into it,
    /// because they enforce different things and one of them must not stop
    /// while the other runs. It holds the registry weakly, so watching a
    /// conversation never keeps alive the thing it is watching.
    /// What starts the next turn of a process-per-turn conversation.
    ///
    /// Attached rather than passed to `init` because the dispatcher that
    /// launches a turn is built FROM this registry, so it cannot exist when
    /// this one does. Set once, by the composition root.
    public func serveTurnsWith(_ launcher: any SessionTurnLauncher) {
        turnLauncher = launcher
    }

    /// Say what this registry is doing, from here on.
    ///
    /// Attached the same way and for the same reason as the turn launcher: the
    /// thing that carries a diagnostic to a client is the transport, and the
    /// transport is built after this actor. A registry nobody attaches one to
    /// says nothing and behaves exactly as it always did — silence is the
    /// default, so no test, no tool and no second process acquires a channel
    /// merely by existing.
    public func diagnose(with sink: any DiagnosticSink) {
        diagnostics = sink
    }

    /// One event, if anybody is listening.
    ///
    /// **Synchronous, by contract.** It is called from `claim` and
    /// `registerSpawn`, whose comments say in as many words that nothing there
    /// may suspend: an `await` between reading a record and committing over it
    /// would let a second claim run in the gap. `DiagnosticSink.say` is
    /// therefore non-suspending, and the sink's own job is to hand the event on
    /// without waiting for a reader.
    private func say(_ event: DiagnosticEvent) {
        diagnostics?.say(event)
    }

    /// Watch this session: its turns, its declarations and its three bounds.
    ///
    /// `bounds` and `continuationField` are the row's, read at the launch and
    /// handed down rather than looked up here — the same discipline the frozen
    /// driver keeps one layer up. A configuration reload must not be able to
    /// move a live conversation's deadlines or tell it to read its handle from
    /// somewhere else.
    public func beginSupervisingSession(of id: DispatchID, bounds: SessionBounds = .unbounded,
                                        continuationField: String? = nil) {
        guard live[id] != nil else { return }
        // Two drivers reach this, and they are told apart by what the guardian
        // IS rather than by asking the record twice: `cowork-session-v1` hands
        // its guardian a conversation, and `resume-per-turn` hands it nothing
        // because its turn 1 is an ordinary launch.
        if guardians[id]?.conversation == nil {
            guard let record = try? records.record(id),
                  ResumePerTurnSession.runs(record), let continuationField else { return }
            conversations[id] = ResumePerTurnConversation(field: continuationField,
                                                          bounds: bounds)
        }
        sessions[id] = Task { [weak self] in
            await self?.superviseSession(of: id, bounds: bounds)
        }
    }

    /// A caller answers the turn this session is waiting on.
    ///
    /// **The claim is durable BEFORE any byte moves**, and the whole validation
    /// happens inside the store's own per-dispatch lock. Deciding outside it
    /// would let two replies read one awaited turn and both be admitted, which
    /// is the race the expected turn exists to close — and a claim already
    /// written down is a turn somebody has to unwind, while a byte already
    /// released is one nobody can recall.
    public func admitReply(_ id: DispatchID, answering expected: Int,
                           with message: String) async -> Result<Admission, TurnRefusal> {
        // Bounded before durable admission, so the request itself cannot become
        // the resource attack — the same discipline the list filter's bounds
        // keep in front of the record walk.
        let bytes = message.utf8.count
        guard bytes <= SessionBound.messageBytes else {
            return .failure(.messageOversized(bytes: bytes, limit: SessionBound.messageBytes))
        }
        guard holdsTheConversation(id) else {
            return .failure(cannotSupplyTheDriver(of: id))
        }
        var minted = 0
        do {
            let durability = try records.amending(id, owner: owner) { current in
                let turn = try Self.claimable(current, id: id, answering: expected)
                minted = turn + 1
                return current.running(turn: minted)
            }
            if case let .notCommitted(because) = durability {
                // Nothing was written down, so nothing may be released. A frame
                // handed to the worker on an admission no reader can see is a
                // turn nothing could later account for.
                return .failure(.couldNotBeRecorded(because))
            }
        } catch let refusal as TurnRefusal {
            return .failure(refusal)
        } catch let refusal as DispatchRecordRefusal {
            guard case let .alreadyTerminal(_, state) = refusal else {
                return .failure(.notASession(id))
            }
            return .failure(.sessionOver(id, state: state))
        } catch {
            return .failure(.notASession(id))
        }
        // Handed over only once the claim stood, and it returns at once: the
        // write is the writer thread's, off this actor entirely, because a
        // worker that stopped reading would otherwise hold the station's
        // ordering point and `cancel` would never be admitted.
        //
        // A process-per-turn conversation has no writer and no pipe: what is
        // handed over is a LAUNCH. It is started in a task of its own for the
        // identical reason — a spawn resolves a workspace, reads an executable
        // and forks, and a `reply` that waited for all of it would hold the
        // station's ordering point exactly as a blocked write would. The
        // acknowledgement is the same one either way and it is worth saying:
        // ADMISSION, never delivery.
        if let conversation = conversations[id] {
            guard let handle = conversation.handle else {
                // Unreachable through the state machine — a conversation
                // without a handle ended at its own turn boundary and could not
                // have been `awaiting_input` for the claim above to stand. It
                // is refused rather than trapped, and refused rather than
                // launched: a turn started with no handle is the silent fresh
                // worker this whole driver exists to prevent.
                _ = await end(id, ResumePerTurnSession.issuedNoHandle, causing: .cancelled)
                return .failure(.sessionOver(id, state: .failed))
            }
            let turn = minted
            Task { await self.beginTurn(id, turn: turn, resuming: handle, carrying: message) }
        } else {
            await guardians[id]?.deliver(turn: minted, message: message)
        }
        return .success(Admission(inResponseTo: expected, turnID: minted))
    }

    /// A caller closes the conversation at the turn they were told it awaited.
    ///
    /// **Closing stdin IS how an interactive worker is told the conversation is
    /// over** (the spike's finding B), so this is a clean ending rather than a
    /// kill: the worker leaves on its own account and its own exit decides the
    /// verdict. That is why nothing here claims one.
    public func finishSession(_ id: DispatchID, answering expected: Int) async
        -> Result<DispatchRecord?, TurnRefusal> {
        guard holdsTheConversation(id) else {
            return .failure(cannotSupplyTheDriver(of: id))
        }
        do {
            // Validated under the record's lock like a reply, and installing
            // nothing: `finish` closes the conversation, it does not add to it.
            // A read-and-then-decide outside the lock would let a `finish` close
            // a later turn than the caller ever saw.
            _ = try records.amending(id, owner: owner) { current in
                _ = try Self.claimable(current, id: id, answering: expected)
                // `nil`, so nothing is installed: `finish` closes the
                // conversation and does not add to it, and a write here would
                // mint a generation for a record that did not change.
                return nil
            }
        } catch let refusal as TurnRefusal {
            return .failure(refusal)
        } catch let refusal as DispatchRecordRefusal {
            guard case let .alreadyTerminal(_, state) = refusal else {
                return .failure(.notASession(id))
            }
            return .failure(.sessionOver(id, state: state))
        } catch {
            return .failure(.notASession(id))
        }
        // A process-per-turn conversation has nothing to close: no worker is
        // alive between turns, so there is no stdin whose EOF would tell one it
        // is over and no exit of its own to judge. `finish` IS the ending here,
        // and it commits the successful last turn exactly as ADR 018 clause 2
        // says a close does — through the same claim protocol every other
        // ending cowork causes goes through, so a cancellation racing it still
        // wins or loses rather than both standing.
        if conversations[id] != nil {
            _ = await end(id, Self.conversationFinished, causing: .cancelled)
            return .success(try? records.record(id))
        }
        await guardians[id]?.endConversation()
        return .success(await settledAfterClosing(id))
    }

    /// The ending a caller's own `finish` commits on a conversation with no
    /// process left to close.
    ///
    /// `succeeded`, because every turn of it succeeded — a failed turn ends the
    /// dispatch and never reaches `awaiting_input`, which is the only state
    /// `finish` may be claimed from. `exitCodeOnly` because that is the channel
    /// the turns were judged through, whatever the last of them exited with.
    private static let conversationFinished = Verdict(
        state: .succeeded, diagnostics: ["session.finished"], strength: .exitCodeOnly)

    // MARK: -

    // MARK: One turn, one process

    /// One turn of a `resume-per-turn` conversation has ended. Decide what that
    /// means, and answer whether this exit was consumed as a TURN boundary.
    ///
    /// `false` for every other dispatch in the product, which is every dispatch
    /// but these: a one-shot's exit, an endpoint's, and a `cowork-session-v1`
    /// worker's are all the dispatch's own ending and go on being published as
    /// one.
    ///
    /// The order below is the design's. The verdict is asked FIRST, because a
    /// turn that failed is a failed turn whatever it printed — reading a handle
    /// out of a run that went wrong and carrying on would continue a
    /// conversation the worker did not finish.
    private func concludedATurn(_ id: DispatchID, exit: ExitStatus) async -> Bool {
        guard var conversation = conversations[id], let guardian = guardians[id] else {
            return false
        }
        guard let current = try? records.record(id),
              !current.state.isTerminal, let session = current.session else { return false }

        let run = await guardian.settled()
        let final = await guardian.completion
        let stream = final?.streamResult
        let verdict = Self.verdict(of: run, declaring: final?.declaration ?? .none,
                                   streamResult: stream, under: guardian.verdictRule,
                                   delivered: final?.delivery)
        guard verdict.state == .succeeded else {
            // Whatever this turn's own ending was, it is the dispatch's. A
            // worker that declared `blocked` inside a turn ends `blocked`, and
            // one that simply exited badly ends `failed` — the station claims
            // either way, because the worker reported an outcome and never
            // chose a destination.
            _ = await end(id, verdict, causing: Self.cause(of: verdict.state))
            return true
        }

        // THIS TURN'S OWN OUTPUT, and never the conversation's accumulated
        // bytes. `ContinuationHandle.read` takes the LAST object carrying the
        // field, so over accumulated output a turn that printed no handle would
        // inherit the previous turn's — and cowork would report a continuation
        // it never witnessed, on a launch that started a worker remembering
        // nothing. It is read through that one door, which is where every rule
        // about what a handle is lives.
        //
        // The SCANNED handle is this turn's own too, and it has to be offered
        // here or the retention bound decides whether a conversation may take a
        // second turn. `retainedOutput` below is a 2000-byte tail on every row
        // whose stream this build cannot extract an answer from, and a worker
        // that announces its handle on line one and then talks — which is the
        // ordinary shape — has it evicted before the tail begins. Measured on a
        // real turn: `output-dropped-bytes: 6839`, the record's own scanned
        // handle present and proven, and this door answering `nil` beside it.
        // Both are per-TURN, because the guardian is: it is the process that
        // ran this turn and no other.
        let turnCapture = await guardian.captured
        let spoken = Self.retainedOutput(of: run, streamResult: stream,
                                         output: guardian.outputKind,
                                         continuationField: conversation.field)
        guard let handle = ContinuationHandle.read(
                  conversation.field,
                  stored: turnCapture?.standardOutput.continuationHandle,
                  from: spoken) else {
            _ = await end(id, ResumePerTurnSession.issuedNoHandle, causing: .cancelled)
            return true
        }

        // The turn stood, so it joins the conversation. Folded in HERE and not
        // at settlement, because settlement folds in the LAST turn — the one
        // that never reached this boundary — and doing both to one turn would
        // write its bytes down twice.
        conversation.accumulate(turnCapture)
        // AND WHAT IT REPORTED PRODUCING, off the same verified statement the
        // verdict above was reached from. Until 2026-09-04 the statement was
        // read for its outcome and its list dropped, and the turn's channel was
        // then removed — so a worker that declared deliverables on turn 1 of 3
        // was told by the tool that what it said decided "what it carried", and
        // the caller never saw any of it.
        conversation.produce(Self.reported(final?.declaration ?? .none))
        // And it must not be folded a second time. The guardian stays in the
        // table until the next launch replaces it, so a `finish` or a `cancel`
        // arriving from `awaiting_input` reaches settlement holding a capture
        // that is already in.
        conversation.lastTurnFolded = true
        conversation.handle = handle
        conversations[id] = conversation

        // Matched under the lock, exactly as a journal result is: a boundary
        // for a turn that is over is a stale event, and durable turn identity
        // is what lets it be rejected — but only against the identity on disk
        // now.
        var moved = false
        amend(id) { current in
            guard current.session?.currentTurn == session.currentTurn else { return nil }
            moved = true
            return current.awaitingInput(after: session.currentTurn)
        }
        guard moved else { return true }
        // Released here, because `awaiting_input` is a point at which the
        // dispatch can make no further progress without the caller.
        release(id)
        return true
    }

    /// Start the next turn: a fresh process, resumed on the handle the last one
    /// issued, carrying the caller's own message.
    ///
    /// Its own task off `admitReply`, so a `reply` answers without waiting for
    /// a spawn — the same reason v1's frame is written on a thread of its own.
    private func beginTurn(_ id: DispatchID, turn: Int, resuming handle: String,
                           carrying message: String) async {
        guard let launcher = turnLauncher else {
            _ = await end(id, Self.noTurnLauncher, causing: .cancelled)
            return
        }
        switch await launcher.launchTurn(id, resuming: handle, carrying: message) {
        case let .launched(deliveredAtExec):
            // AN ENDING MAY HAVE WON WHILE THE SPAWN WAS RUNNING, and this is
            // the one window in this driver where a worker could outlive the
            // thing answerable for it. `launchTurn` suspends — it reads the
            // record, reloads the row, resolves the workspace and forks — and a
            // `cancel` arriving inside it settles the record, gives the slot up
            // and takes the guardian away. The launch then attaches a LIVE
            // worker to a dispatch that is already over: nothing supervises it,
            // the drain has given up its slot, and it goes on running in the
            // user's directory with nothing able to stop it.
            //
            // So the ending is re-read HERE, with no suspension between the
            // read and the containment, and the worker this call just made is
            // stopped. No evidence is settled: the ending that won settled its
            // own, and a second settlement written over it would replace a real
            // transcript after the waiters it released had already gone.
            guard conversations[id] != nil, let current = try? records.record(id),
                  !current.state.isTerminal else {
                if let orphan = takeGuardian(of: id) { _ = await orphan.terminate(.cancelled) }
                return
            }
            // Only where the exec IS the delivery. A row that writes its task
            // to the worker's stdin has a hand-over cowork has not watched
            // finish, and `complete` there would vouch for bytes nobody saw
            // arrive — the turn boundary settles it honestly instead.
            // A new process, with rings of its own: whatever settlement folds
            // in from here is this turn's and has not been counted.
            conversations[id]?.lastTurnFolded = false
            guard deliveredAtExec else { return }
            amend(id) { current in
                guard current.session?.currentTurn == turn else { return nil }
                return current.transferring(.complete)
            }
        case let .failed(because):
            // A turn nothing is running. The claim goes through the one ending
            // protocol like every other, so a cancellation that arrived while
            // the spawn was failing still decides which of them stands.
            _ = await end(id, Self.turnCouldNotStart(because), causing: .cancelled)
        }
    }

    /// The ending a turn that could not be started commits.
    ///
    /// `cancelled` rather than `failed`, on `transferFaulted`'s reasoning:
    /// nothing about the worker went wrong, because there is no worker — the
    /// launch never happened, and `failed` would say the work failed when the
    /// work was never begun.
    private static func turnCouldNotStart(_ because: String) -> Verdict {
        Verdict(state: .cancelled,
                diagnostics: ["session.turn-not-started", "reason=\(because)"],
                strength: .exitCodeOnly, cause: .cancelled(.inputDeliveryFault))
    }

    /// The ending a conversation gets when this registry was never given
    /// anything that could launch a turn.
    ///
    /// Reachable only from a build that wired a registry without one, and said
    /// out loud rather than swallowed: a caller whose reply was ADMITTED and
    /// then silently did nothing would wait on a turn that is never coming.
    private static let noTurnLauncher = Verdict(
        state: .cancelled, diagnostics: ["session.no-turn-launcher"],
        strength: .exitCodeOnly, cause: .cancelled(.inputDeliveryFault))

    /// The guardian this process holds for a live session, or `nil`.
    ///
    /// `nil` is the honest answer for a second cowork over the same records
    /// root: it can READ the conversation — refusing that would make another
    /// server's work invisible rather than merely unmanageable — and it holds
    /// no pipe, so it cannot carry a turn.
    private func guardianSpeakingFor(_ id: DispatchID) -> Guardian? {
        guard let guardian = guardians[id], guardian.conversation != nil else { return nil }
        return guardian
    }

    /// Whether THIS process can carry a turn of this dispatch's conversation.
    ///
    /// Two drivers, two things to hold, and the same answer either way: a held
    /// pipe for `cowork-session-v1`, and for `resume-per-turn` the handle the
    /// last turn issued — without which the next launch would start a worker
    /// that remembers nothing. `false` is the honest answer for a second cowork
    /// over the same records root, which can READ the conversation and holds
    /// neither.
    private func holdsTheConversation(_ id: DispatchID) -> Bool {
        guardianSpeakingFor(id) != nil || conversations[id] != nil
    }

    /// The refusal a process that holds no worker for this session owes.
    ///
    /// It NAMES the driver the dispatch froze, because the alternative is the
    /// quiet failure: framing the next turn under a protocol this process
    /// happens to hold would deliver a message nobody sent, and the worker
    /// would answer it.
    private func cannotSupplyTheDriver(of id: DispatchID) -> TurnRefusal {
        guard let record = try? records.record(id) else { return .notASession(id) }
        guard let session = record.session else { return .notASession(id) }
        guard !record.state.isTerminal else {
            return .sessionOver(id, state: record.state)
        }
        return .driverUnavailable(session.driver.identifier)
    }

    /// Whether this record's conversation may be claimed at the turn named,
    /// and the turn if it may.
    ///
    /// **Four causes, four distinct refusals.** A turn of zero, a negative one
    /// and one beyond the current are not turns the session has moved past —
    /// they were never minted at all, and answering all four with one message
    /// would tell a caller to re-read a conversation whose numbering they had
    /// simply got wrong.
    private static func claimable(_ record: DispatchRecord, id: DispatchID,
                                  answering expected: Int) throws(TurnRefusal) -> Int {
        guard let session = record.session else { throw .notASession(id) }
        guard record.state == .awaitingInput else {
            guard record.state == .running else {
                throw .sessionOver(id, state: record.state)
            }
            // A second reply is REFUSED, never queued: queuing would make cowork
            // the owner of an ordering nobody asked it to keep.
            throw .turnInFlight(id, turn: session.currentTurn)
        }
        guard expected > 0, expected <= session.currentTurn else {
            throw .unknownTurn(named: expected, current: session.currentTurn)
        }
        guard expected == session.currentTurn else {
            throw .staleTurn(named: expected, awaiting: session.currentTurn)
        }
        // The turn number comes off DISK, and the next one is this plus one.
        // A record carrying `Int.max` — planted, or written by a build nobody
        // has yet — is echoed by `status` as the turn to answer, handed back by
        // a caller following the documented flow, and would trap on the
        // addition. A trap takes the whole station down, with every other
        // dispatch's worker still running: a refusal is the only proportionate
        // answer to a conversation whose numbering cannot advance.
        guard session.currentTurn < Int.max else {
            throw .turnCountExhausted(id, at: session.currentTurn)
        }
        return expected
    }

    /// Hold until the worker cowork just said goodbye to has actually gone.
    ///
    /// Polled rather than waited on through `wait`, and the reason is exactly
    /// the widening: `wait` returns on `awaiting_input`, which is the state
    /// this record is still in — so it would answer instantly with the very
    /// conversation the caller has just closed.
    private func settledAfterClosing(_ id: DispatchID) async -> DispatchRecord? {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if let current = try? records.record(id), isFinished(current) { return current }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return try? records.record(id)
    }

    /// One session, watched from its first turn to its ending.
    ///
    /// Polled rather than pushed, and that is a decision about trust as much as
    /// about mechanism: the turn journal and the declaration channel are FILES
    /// a worker appends to, so there is nothing to subscribe to and a reader
    /// that arrived mid-write must simply look again. A line it cannot parse is
    /// skipped rather than faulted, because a half-written last line is the
    /// ordinary case and not damage.
    /// `bounds` arrive from the launch rather than off a guardian, because a
    /// process-per-turn conversation has a DIFFERENT guardian each turn and the
    /// bounds belong to the conversation. For `cowork-session-v1` they are the
    /// identical value its `Guardian.Conversation` was handed.
    private func superviseSession(of id: DispatchID, bounds: SessionBounds) async {
        let opened = ContinuousClock.now
        var turnBegan = opened
        var waitingSince: ContinuousClock.Instant?
        var observedTurn = 1
        var consumed = 0

        var unreadable = 0

        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(25))

            // Three answers, and the old `try?` collapsed them into one exit.
            // A record that is absent or terminal has nothing left to
            // supervise; one that could not be read RIGHT NOW is a different
            // fact, and abandoning the loop for it stops all three bounds
            // being enforced with nothing to restart them —
            // `relinquishIfSettled` reasons the opposite way on exactly this
            // question, and for exactly this reason. Bounded, because a store
            // that has genuinely gone is not something to poll for ever.
            let current: DispatchRecord
            do {
                guard let read = try records.record(id) else { return }
                current = read
            } catch {
                unreadable += 1
                guard unreadable < Self.readsBeforeAbandoningASession else { return }
                continue
            }
            unreadable = 0
            guard !current.state.isTerminal, let session = current.session else { return }

            // RE-READ every pass, never captured once. A process-per-turn
            // conversation has a different guardian each turn and NONE between
            // them, so a supervisor holding turn 1's would be asking a reaped
            // worker about turn 3 — and asking a guardian that is simply absent
            // is the ordinary state of a conversation waiting for its caller,
            // not a reason to stop enforcing three bounds.
            let guardian = guardians[id]

            // A new turn resets the per-turn bound, and only a new turn does. A
            // bound re-armed by anything else would be one a caller could keep
            // pushing away by asking questions.
            if session.currentTurn != observedTurn {
                observedTurn = session.currentTurn
                turnBegan = .now
            }
            waitingSince = current.state == .awaitingInput ? (waitingSince ?? .now) : nil

            // 1 · what became of the bytes of a turn already admitted.
            //
            // Matched against the record as it reads INSIDE the lock, never
            // against the snapshot above. `transferSettlements()` is a
            // destructive take, and the read here suspends to reach the
            // guardian — so a `reply` committing the next turn in that window
            // would have a settlement for turn N+1 compared against a stale
            // N, dropped, and dropped PERMANENTLY: the `input_delivery_fault`
            // ending would never happen and a turn timeout would be reported
            // in its place. The converse writes `complete` over whatever the
            // record says now. `admitReply` documents this rule for itself;
            // this is the same rule, and it was missing here.
            for settled in await guardian?.transferSettlements() ?? [] {
                guard settled.settlement != .pending else { continue }
                var claimed = false
                amend(id) { current in
                    guard current.session?.currentTurn == settled.turn else { return nil }
                    claimed = true
                    return current.transferring(settled.settlement)
                }
                guard claimed, settled.settlement == .fault else { continue }
                // The settlement rides WITH the terminal claim rather than
                // vanishing: written first, under the lock, so the record says
                // which turn's transfer broke — then the ending that broke it.
                _ = await end(id, Self.transferFaulted, causing: .cancelled)
                return
            }

            // 2 · what the worker said about the turn it was given.
            let results = await guardian?.turnResults() ?? []
            if consumed < results.count {
                let result = results[consumed]
                consumed += 1
                // Matched under the lock for the same reason. A result for a
                // turn that is over is a stale event, and durable turn
                // identity is exactly what lets it be rejected — but only if
                // the identity it is compared against is the one on disk now.
                var matched = false
                amend(id) { current in
                    guard current.session?.currentTurn == result.turn else { return nil }
                    matched = true
                    // A failed turn installs nothing here: the ending is a
                    // CLAIM, and claiming it inside an amend would be two
                    // writers deciding one record's ending.
                    return result.succeeded ? current.awaitingInput(after: result.turn) : nil
                }
                if matched {
                    guard result.succeeded else {
                        // ADR 018 clause 2: only a SUCCESSFUL turn returns the
                        // dispatch to the caller. The station still claims —
                        // the worker reported an outcome, it did not choose a
                        // destination.
                        _ = await end(id, Self.turnFailed, causing: .cancelled)
                        return
                    }
                    // Released here, because `awaiting_input` is a point at
                    // which the dispatch can make no further progress without
                    // the caller — which is the sentence `wait` keeps.
                    release(id)
                    waitingSince = .now
                    continue
                }
            }

            // 3 · a terminal declaration made INSIDE a session.
            //
            // `needs_input` and `blocked` never become aliases for
            // `awaiting_input`: one says the worker has gone, the other says it
            // is still there, and that is the whole feature. A statement cowork
            // cannot yet parse is passed over rather than believed — the
            // journal is append-only and a mid-write read is ordinary.
            //
            // **A declared `succeeded` or `failed` does NOT end a session here,
            // and `Verdict.declaring` returning `nil` is how that is enforced
            // rather than remembered.** Those two are weighed against how the
            // process actually stopped, and inside a live session it has not:
            // the worker is still there, warm, between turns. Ending on the
            // claim alone would let a worker close its own conversation by
            // saying it was finished — which is exactly the ownership ADR 018
            // clauses 4 and 5 keep with the station. It settles when the process
            // exits, like every other dispatch, and the claim decides how that
            // ending is judged.
            if case let .declared(statement) = await guardian?.declarationSoFar() ?? .none,
               let stopped = Verdict.declaring(statement) {
                _ = await end(id, stopped, causing: .cancelled)
                return
            }

            // 4 · the three bounds, each measured only where the row declared
            // it. An undeclared bound is absent, not enormous: nothing below
            // may produce a `timed_out` for a limit nobody chose.
            //
            // Total first: it is the one a caller cannot extend, and a session
            // that has outlived it has outlived every other question about it.
            if let total = bounds.total, opened.duration(to: .now) >= total {
                _ = await end(id, Self.expired(.total), causing: .timedOut)
                return
            }
            if current.state == .awaitingInput {
                // The `continue` is UNCONDITIONAL, and that is the whole shape
                // of this branch. Falling through to the turn bound while
                // waiting for a human would charge a person's thinking time to
                // the worker and end the conversation with `turn` — the exact
                // untruth the three separate bounds exist to prevent.
                if let inputWait = bounds.inputWait, let since = waitingSince,
                   since.duration(to: .now) >= inputWait
                {
                    // A human is slow, not a hang. Reporting this as the turn
                    // limit would say the worker overran when it had finished.
                    _ = await end(id, Self.expired(.inputWait), causing: .timedOut)
                    return
                }
                continue
            }
            if let turnBound = bounds.turn, turnBegan.duration(to: .now) >= turnBound {
                // The phase says which half of the turn ran out, and it is what
                // settles input delivery as part of THIS bound rather than a
                // fourth deadline wearing the same name.
                let phase: TimeoutPhase =
                    session.inputTransfer == .pending ? .inputDelivery : .workerExecution
                _ = await end(id, Self.expired(.turn, phase: phase), causing: .timedOut)
                return
            }
        }
    }

    /// Change this record's live conversation, best effort.
    ///
    /// Best effort on purpose and it never throws: every caller here is inside
    /// the supervision loop, and a record that has ended underneath it is the
    /// ordinary way this loop finds out it is done. The next pass reads the
    /// ending and leaves.
    private func amend(_ id: DispatchID, _ change: (DispatchRecord) -> DispatchRecord?) {
        _ = try? records.amending(id, owner: owner) { change($0) }
    }

    /// How many consecutive unreadable reads a session supervisor tolerates
    /// before it stops.
    ///
    /// A count rather than for ever, and a count rather than one. A store that
    /// is momentarily unreadable is a fact about right now — the record is
    /// renamed into place, so a reader can lose one race — and abandoning three
    /// bounds over it leaves a worker nothing enforces. A store that is
    /// genuinely gone is not something to poll until the process dies.
    private static let readsBeforeAbandoningASession = 40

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
        // Same answer surface as a natural exit: a stream-json row that was
        // cancelled after printing a result still surfaces that result, and an
        // exit-code row stays byte-identical to the raw transcript.
        let stream = await guardian.completion?.streamResult
        let field = (try? records.record(id))?.continuation?.field
        // ONE DISPATCH, ONE SEALED GENERATION — so a conversation that ran as
        // several processes settles as everything its turns said, with this
        // last one folded in. A record carries a single `CaptureState`, which
        // is what decides this: per-turn generations would be a list on the
        // record and a schema change reaching every reader. A build that sealed
        // only the process that happened to run last would lose the answer the
        // caller asked for first, and on a three-turn conversation that is two
        // thirds of it.
        //
        // `sealing` and not `accumulate`: the turns that reached a boundary are
        // already in, and this is the one that did not.
        //
        // Only a conversation widens anything. Every dispatch without one — the
        // whole of the shipped product — settles the run and the capture it
        // always did, byte for byte, because this is not a place to make a
        // one-shot's evidence travel through a second derivation for nothing.
        let last = await guardian.captured
        let whole = conversations[id]?.sealing(last)
        // This turn's own report, read once and folded the same way its capture
        // is — off the verified statement, never scraped out of the transcript.
        let reported = Self.reported(await guardian.completion?.declaration ?? .none)
        settleEvidence(id,
                       output: Self.retainedOutput(of: whole.map { Self.spanning(run, $0) } ?? run,
                                                   streamResult: stream,
                                                   output: guardian.outputKind,
                                                   continuationField: field),
                       containment: containment,
                       sawEOF: await guardian.completion?.sawEOF ?? .unknown,
                       captured: whole ?? last,
                       // A worker cowork stopped may still have issued a handle
                       // before it was stopped, and the capture holds it: the
                       // ending decides nothing about what the run published.
                       //
                       // The LAST turn's capture and never the whole
                       // conversation's, for the reason the per-turn read
                       // above gives: accumulated bytes would let a turn that
                       // issued nothing inherit an earlier turn's handle, and
                       // a stale handle resumes the wrong place.
                       continuationHandle: last?.standardOutput.continuationHandle,
                       usage: UsageEvidence(source: .cliUsageNotSupported),
                       // And what it reported producing before it was stopped.
                       // A worker cowork cancelled may well have finished the
                       // work and reported it a moment before the signal
                       // arrived; the ending is cowork's, and throwing away
                       // the report with it would lose the only account of
                       // what the run left behind.
                       //
                       // THE WHOLE CONVERSATION'S, where there is one, for the
                       // reason the capture above is: a dispatch is one record
                       // with one list, and a turn that reported something is
                       // a turn of this dispatch. `sealing` keeps the last
                       // turn from being counted twice on a `finish` arriving
                       // from `awaiting_input`, exactly as it does for output.
                       deliverables: conversations[id]?.sealing(reported: reported)
                           ?? reported)
    }

    /// Carry out an ending that has already been committed against a RELAY, and
    /// write down what its receive produced.
    ///
    /// The receive is stopped and then WAITED FOR, in that order and both. A
    /// terminal record whose transcript has not arrived is incomplete while
    /// looking final, and sealing the moment the winner was chosen would throw
    /// away bytes cowork had actually received.
    private func carryOut(with relay: EndpointRelay, for id: DispatchID) async {
        relay.stopWaiting()
        let outcome = await relay.settled()
        settleEvidence(id, output: outcome.output, containment: .unchecked,
                       sawEOF: outcome.sawEOF, captured: outcome.captured,
                       usage: outcome.usage)
    }

    /// The run that ended, described over everything the dispatch's workers
    /// said rather than only the last of them.
    ///
    /// The EXIT is the last process's and stays so — that is what ended, and
    /// there is no such thing as a conversation's exit code. Only the
    /// transcripts widen, and only when there is a wider capture to widen them
    /// to: for every one-shot dispatch in the product `whole` is the run's own
    /// capture and this returns the run untouched.
    private static func spanning(_ run: CompletedRun,
                                 _ whole: CapturedOutput) -> CompletedRun {
        CompletedRun(exitStatus: run.exitStatus,
                            standardOutput: whole.standardOutput.summarised,
                            standardError: whole.standardError.summarised,
                            terminatedBySignal: run.terminatedBySignal,
                            reachedDeadline: run.reachedDeadline)
    }

    /// Settle an ending that had no worker behind it.
    ///
    /// A claim that wins for a dispatch nothing was spawned for still has to
    /// settle. `wait` waits for the ending AND its evidence, so a record left
    /// `pending` here would hold every waiter for ever on a transcript nobody
    /// is going to send. `unchecked` and `unknown` are the honest pair — the
    /// same two ADR 018 clause 16 gives owner loss, and for the same reason:
    /// they say what was never checked instead of implying it was.
    ///
    /// Usage is `nil`, not `not_reported`: there was no transport observation
    /// at all, and claiming one would invent a fact nobody made.
    private func settleWithoutAWorker(_ id: DispatchID) {
        settleEvidence(id, output: nil, containment: .unchecked, sawEOF: .unknown,
                       usage: nil)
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
                                declaring declared: DeclarationChannel.Read,
                                streamResult: VerifiedStreamJSONResult? = nil,
                                under rule: Descriptor.VerdictRule = .exitCode,
                                delivered: FinalStatus.Delivery?) -> Verdict {
        var judged = Self.verdict(of: run, declaring: declared,
                                  streamResult: streamResult, under: rule)
        // A worker that exited zero without ever holding its brief was judged
        // a success on evidence that says otherwise — the exit code was the
        // only witness called (ADR 001 clause 7). Only a would-be success is
        // demoted: every other ending already tells the truth about the run,
        // and the hand-over fact rides in the diagnostics either way a reader
        // needs it. `nil` is a run with no reap-carried delivery at all —
        // an ending settled without a guardian — which stays as judged
        // rather than being failed over a fact nobody measured.
        if judged.state == .succeeded, let delivered, delivered != .complete {
            judged = Verdict(state: .failed,
                             diagnostics: judged.diagnostics + ["task.delivery=\(delivered.rawValue)"],
                             strength: judged.strength,
                             cause: judged.cause)
        }
        // `stream.result.absent` means no complete final frame was found. When
        // the stdout summary also dropped bytes, absence and eviction are two
        // different observations: a caller must not read the former as silence.
        guard rule == .declaredResult, streamResult == nil,
              judged.diagnostics.contains("stream.result.absent"),
              run.standardOutput.droppedBytes > 0 else {
            return judged
        }
        return Verdict(state: judged.state,
                       diagnostics: judged.diagnostics
                           + ["stream.result.output-dropped-bytes=\(run.standardOutput.droppedBytes)"],
                       strength: judged.strength,
                       cause: judged.cause)
    }

    private static func verdict(of run: CompletedRun,
                                declaring declared: DeclarationChannel.Read,
                                streamResult: VerifiedStreamJSONResult? = nil,
                                under rule: Descriptor.VerdictRule = .exitCode) -> Verdict {
        // `run.ending` and never `run`. The projection is written out at every
        // one of these call sites rather than hidden inside an overload,
        // because the point of obligation 1 is that reaching a verdict from
        // anything transcript-bearing should be a thing somebody has to TYPE.
        // A convenience overload that quietly discarded the bytes would read
        // like the verdict had seen them and chosen not to care, which is the
        // impression the firewall exists to prevent.
        //
        // The stream-result parse reached this seam beside the declaration,
        // and never inside Verdict: Guardian opened that one typed door from
        // the frozen raw capture, and Verdict takes only its verified result.
        // An `exit_code` row never opened that door at all.
        let ending = run.ending
        switch declared {
        case .none:
            if rule == .declaredResult {
                return Verdict.of(ending, streamResult: streamResult)
            }
            return Verdict.of(ending)
        case let .declared(statement):
            return Verdict.of(ending, declaring: statement)
        case let .refused(why):
            let judged: Verdict
            if rule == .declaredResult {
                judged = Verdict.of(ending, streamResult: streamResult)
            } else {
                judged = Verdict.of(ending, declaring: nil)
            }
            return Verdict(state: judged.state,
                           diagnostics: judged.diagnostics + [why],
                           strength: judged.strength,
                           // The CAUSE travels too. This is the only site that
                           // rebuilds a verdict field by field, which is
                           // exactly why it was the only one that lost it: a
                           // run that reached its ceiling AND had its channel
                           // refused came out a bare `timed_out`, and a bare
                           // timeout is a record no reader can rebuild.
                           // Adding a diagnostic must not quietly remove an
                           // ending's cause.
                           cause: judged.cause)
        }
    }

    /// What a caller is shown as the worker's answer, for the configured output
    /// kind.
    ///
    /// For `stream_json_result` the answer is the verified `result` field when
    /// present, otherwise the joined `errors`. The continuation handle rides
    /// beside it as a one-line JSON object carrying the configured field, so
    /// `ContinuationHandle.read` still finds `session_id` (or whatever the row
    /// named) without the full progress stream drowning the answer surface.
    /// Every other kind keeps the raw transcript, byte for byte.
    private static func retainedOutput(of run: CompletedRun,
                                       streamResult: VerifiedStreamJSONResult?,
                                       output: Descriptor.Output,
                                       continuationField: String?) -> RetainedOutput {
        guard output == .streamJSONResult, let streamResult else {
            return RetainedOutput(standardOutput: run.standardOutput,
                                  standardError: run.standardError)
        }
        let answer: String
        if let result = streamResult.result {
            answer = result
        } else if !streamResult.errors.isEmpty {
            answer = streamResult.errors.joined(separator: "\n")
        } else {
            answer = ""
        }
        var text = answer
        if let field = continuationField, let sessionID = streamResult.sessionID,
           !field.isEmpty, !sessionID.isEmpty,
           let line = try? JSONSerialization.data(
               withJSONObject: [field: sessionID], options: [.sortedKeys]),
           let encoded = String(data: line, encoding: .utf8) {
            text = answer.isEmpty ? encoded : answer + "\n" + encoded
        }
        // The retained answer is whole text by construction; droppedBytes from
        // the raw ring still travel so a truncated CAPTURE is not reported as
        // complete merely because the extracted field fit.
        return RetainedOutput(
            standardOutput: Transcript(text: text,
                                       droppedBytes: run.standardOutput.droppedBytes,
                                       isValidText: true,
                                       // The replacement happened in the ring,
                                       // so this extracted answer is already
                                       // redacted — and the FACT of it travels
                                       // with the count rather than being lost
                                       // at the extraction (ADR 006 clause 7).
                                       redactions: run.standardOutput.redactions),
            standardError: run.standardError,
            // WHAT COWORK DID TO THE TRANSCRIPT, recorded beside the bytes it
            // did it to. `output` pages the raw capture sealed elsewhere in this
            // file, so these two surfaces genuinely serve different bytes — and
            // until this was written down, neither said so. Recorded here rather
            // than derived at read time because a configuration file can change
            // between a settlement and a reader.
            // MEASURED, pinning this to `nil`: the journey's extracted arm
            // reddens — both surfaces say `transcript` while the bytes differ —
            // and its raw arm stays green. The word is tracking the bytes rather
            // than the arm's name.
            extractedBy: output)
    }

    /// The ending a cancellation commits. `cancelled.requested` says who asked,
    /// which is the one thing that separates this from every other way a
    /// dispatch is stopped.
    private static let cancelled = Verdict(state: .cancelled,
                                           diagnostics: ["cancelled.requested"],
                                           strength: .exitCodeOnly,
                                           cause: .cancelled(.callerRequested))

    /// The ending a shutdown commits. `cancelled`, never `failed`: no worker
    /// outcome was observed at all, and the loss of the process holding a
    /// dispatch is an orchestrator event rather than something the worker did
    /// (ADR 018 clause 16).
    private static let abandoned = Verdict(state: .cancelled,
                                           diagnostics: ["cancelled.shutdown"],
                                           strength: .exitCodeOnly,
                                           cause: .cancelled(.shutdown))

    /// The ending the ceiling commits. `deadline` names which limit was
    /// reached, so the diagnostics carry the cause without a terminal state per
    /// bound (ADR 018 clause 8).
    private static let overran = Verdict(state: .timedOut,
                                         diagnostics: ["deadline"],
                                         strength: .exitCodeOnly,
                                         // The dispatch ceiling IS the total
                                         // bound. A bare `timed_out` cannot be
                                         // written down at all now, and naming
                                         // it here is what stops a session that
                                         // sat waiting for a person reading
                                         // exactly like a worker that wedged.
                                         cause: .timedOut(limit: .total, phase: nil))

    /// The three endings cowork itself commits over an ENDPOINT dispatch.
    ///
    /// Each is its CLI counterpart with two differences, and both are the same
    /// difference twice. The strength is the endpoint's, because there is no
    /// exit code to have read in any ending an endpoint dispatch can reach —
    /// not when cowork cancels it, not when its deadline expires, and not when
    /// cowork leaves. And each carries `endpoint.remote_outcome=unknown`,
    /// because cowork stopping its wait is never the provider stopping: the
    /// generation may still be running, billing and logging, and a bare
    /// `cancelled` reads as though it were not.
    private static let relayCancelled = Verdict(
        state: .cancelled,
        diagnostics: ["cancelled.requested", "endpoint.remote_outcome=unknown"],
        strength: .finishReasonOnly, cause: .cancelled(.callerRequested))

    private static let relayAbandoned = Verdict(
        state: .cancelled,
        diagnostics: ["cancelled.shutdown", "endpoint.remote_outcome=unknown"],
        strength: .finishReasonOnly, cause: .cancelled(.shutdown))

    private static let relayOverran = Verdict(
        state: .timedOut, diagnostics: ["deadline", "endpoint.remote_outcome=unknown"],
        strength: .finishReasonOnly, cause: .timedOut(limit: .total, phase: nil))

    /// The ending one of a session's three measured bounds commits.
    ///
    /// Built rather than constant, because which bound expired — and, for the
    /// per-turn one, which half of the turn it expired in — is the whole of
    /// what makes the state honest.
    private static func expired(_ limit: TimeoutLimit, phase: TimeoutPhase? = nil) -> Verdict {
        Verdict(state: .timedOut,
                diagnostics: ["deadline", "limit=\(limit.rawValue)"]
                    + (phase.map { ["phase=\($0.rawValue)"] } ?? []),
                strength: .exitCodeOnly,
                cause: .timedOut(limit: limit, phase: phase))
    }

    /// The ending a broken input channel commits.
    ///
    /// `cancelled`, and never `failed`: nothing about the WORKER went wrong —
    /// it is alive and it did its turn — only the channel to it broke, and
    /// `failed` would say the work failed when the work never got the message.
    /// The station claims, and then it contains.
    private static let transferFaulted = Verdict(
        state: .cancelled, diagnostics: ["cancelled.input-delivery-fault"],
        strength: .exitCodeOnly, cause: .cancelled(.inputDeliveryFault))

    /// The ending a worker's own failed turn commits (ADR 018 clause 2). A
    /// failed turn ends the dispatch rather than returning it to the caller.
    private static let turnFailed = Verdict(state: .failed,
                                            diagnostics: ["session.turn-failed"],
                                            strength: .declared)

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
        admit(id)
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
        // The carrier goes with the slot, and its outcome is written down as
        // something OBSERVED rather than assumed. It happens BEFORE the waiters
        // are released, which is the ordering that makes the fact readable: a
        // caller whose `wait` returned would otherwise read a status for a
        // dispatch whose prose was still being taken away.
        //
        // Nothing weaker than `isFinished` may reach here. A carrier taken away
        // at the ending alone would be pulled out from under a worker that is
        // still draining into the record.
        if let carrier = carriers.removeValue(forKey: id), let standing = current.standing {
            _ = try? records.noteStanding(id, standing.cleanedUp(carrier.relinquish()),
                                          owner: owner)
        }
        // And the MCP config, on the same rule and at the same moment: while
        // there is still a worker draining into this record there may still be a
        // harness holding the file open.
        releaseToolServerConfig(id)
        // The guardian goes with the slot, on the same rule. While there is
        // still a worker this process is answerable for, there must still be
        // something able to stop it.
        guardians[id] = nil
        // And the relay, on the same rule and for the same reason: this
        // dispatch's receive has settled, so there is nothing left to reach.
        relays[id] = nil
        // And the conversation, which outlived every guardian it had. It is
        // released HERE and not at the ending, on the same rule as the
        // guardian: it holds the handle the next turn would be launched with,
        // and while a turn could still be started there must still be something
        // holding what would start it.
        conversations[id] = nil
        // And the ceiling goes with both, here and nowhere else. Released
        // anywhere earlier it would be a limit nobody enforces, which is the
        // worse of the two failures: an abandoned sleep costs memory, an
        // unenforced ceiling costs a worker that runs for ever.
        supervisors.removeValue(forKey: id)?.cancel()
        // And the conversation's watcher with it, on the same rule: there is no
        // session left to supervise once the dispatch is genuinely over, and a
        // loop left polling a settled record is a resident server growing all
        // day for no reader's benefit.
        sessions.removeValue(forKey: id)?.cancel()
        // And the question watcher, on the same rule as all four above: there
        // is no worker left to ask anything once the dispatch is genuinely
        // over, and a loop polling a settled dispatch's journal is a resident
        // server growing all day for no reader's benefit.
        questionWatchers.removeValue(forKey: id)?.cancel()
    }

    /// Whether this dispatch is genuinely OVER: the ending AND its evidence.
    ///
    /// Both facts, not just the ending. A terminal record with a pending
    /// settlement is incomplete while looking final, and a worker may still be
    /// draining into it — so this is what gives up the slot, the guardian and
    /// the ceiling, and nothing weaker may.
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
        // Said whether or not the note itself lands. The fault happened; a
        // reader watching this session should not have to find it later in a
        // status they had no reason to read. The REASON stays behind: it is the
        // store's free text — a path, a system error — and a diagnostic carries
        // cowork's own facts and nothing anybody else wrote.
        say(.settlementFaulted(dispatch: id))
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

    /// One waiter's CALLER has gone.
    ///
    /// The expiry's twin, and everything it deliberately does NOT do is the
    /// point. It marks no `ranOut`, because no limit ran out — a wait released
    /// this way learned that its caller left, which is a different thing from a
    /// ceiling and must not be reported as one. It counts nothing towards
    /// `waitsRunOut`, because nothing about this dispatch has run out. It writes
    /// nothing at all: the record, the worker and every other waiter are exactly
    /// as they were.
    ///
    /// A ticket with no continuation is a wait that has already been answered,
    /// and this is a no-op for it. Cancellation is advisory in the specification
    /// and best-effort here: arriving too late is the ordinary case, not a
    /// failure.
    private func abandon(_ ticket: Ticket, of id: DispatchID) {
        guard let continuation = waiting[id]?.removeValue(forKey: ticket) else { return }
        if waiting[id]?.isEmpty == true { waiting[id] = nil }
        continuation.resume()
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
        // Marked HERE, where the limit is what did it. Anywhere else and the
        // fact would have to be guessed at from a state that cannot carry it.
        ranOut.insert(ticket)
        waitsRunOut[id, default: 0] += 1
        continuation.resume()
    }
}

// MARK: - A worker that stopped to ask, and the caller who can answer

/// THE OTHER WAY A DISPATCH CAN NEED ITS CALLER, and it is not a session.
///
/// A conversation waits between turns and says so in the record: the state
/// becomes `awaiting_input`, `superviseSession` releases the waiters, and every
/// reader knows what is going on. A one-shot worker that calls `ask_parent` does
/// none of that. It is still `running` — it holds its context and its process,
/// and it is going to carry on the moment somebody tells it a thing — so the
/// record cannot say it is waiting without lying about what it is.
///
/// So the question lives in the journal rather than in the state, and this is
/// the half that makes it act like a state anyway: a watcher that releases the
/// waiters, and an answer path that writes where the worker is looking. Kept in
/// its own section because the session's machinery is not being extended — a
/// question is not a turn, it has no driver, it frames nothing, and a build that
/// routed one through `admitReply` would be delivering it as a conversation
/// message no worker's protocol expects.
extension Registry {
    /// Start watching this dispatch for a question its worker stops on.
    ///
    /// Started beside the ceiling and the session watcher, for every dispatch,
    /// because any worker may have been given the child tool surface and a
    /// one-shot worker is the one most likely to hit a fork nobody anticipated.
    ///
    /// Nothing is watched for a dispatch this registry no longer holds a worker
    /// for, or for a cowork with no durable root to hold a journal — in the
    /// second case the worker was never given a journal it could ask through,
    /// so there is nothing to watch by construction.
    ///
    /// `bounds` are the row's, handed down from the launch exactly as the
    /// session watcher's are. Only `inputWait` is read here, and only where a
    /// row declared one: a bound nobody chose is absent, never enormous, and
    /// nothing below may produce a `timed_out` for a limit nobody set.
    public func beginWatchingForQuestions(of id: DispatchID,
                                          bounds: SessionBounds = .unbounded) {
        guard live[id] != nil, let journal = workerJournal(for: id) else { return }
        questionWatchers[id] = Task { [weak self] in
            await self?.watchForQuestions(of: id, in: journal, bounds: bounds)
        }
    }

    /// The question this dispatch's worker is stopped on and waiting for its
    /// caller to answer, or `nil`.
    ///
    /// Gated on the record NOT being terminal, and that is not belt and braces.
    /// The journal outlives the run, so a dispatch that ended with a question
    /// outstanding has one in its journal for ever — and a `wait` released by it
    /// would return instantly, for ever, on a dispatch nobody can answer.
    func askedOfTheCaller(_ id: DispatchID, in record: DispatchRecord) -> WorkerQuestion? {
        guard !record.state.isTerminal else { return nil }
        // SEALED, because this is the one read whose answer stops the caller.
        // A question nobody's worker asked, written into a guessable directory,
        // released every `dispatch_wait` on this dispatch instantly and for
        // ever, and put words in front of a person as their child's.
        return workerJournal(of: record)?.pending
    }

    /// Watch one dispatch's journal, and release its waiters when it asks.
    ///
    /// **Released once per question and never once per pass.** A loop that
    /// released on every beat while a question stood would turn `dispatch_wait`
    /// into a busy poll for every caller on the machine — and the ONE number
    /// that tells one question from the next is the question's own, which is
    /// cowork's to mint precisely so this comparison is possible.
    private func watchForQuestions(of id: DispatchID, in journal: WorkerJournal,
                                   bounds: SessionBounds) async {
        /// The question the waiters have already been released for.
        var released: Int?
        /// When it was first seen, for the row's own input bound.
        var asking: ContinuousClock.Instant?
        /// How many reads in a row this store has not answered.
        var unreadable = 0

        while !Task.isCancelled {
            // A HUNDRED MILLISECONDS, where the session watcher beats every
            // twenty-five. A turn result is machine-paced and the next turn
            // cannot start until it is read; a question is answered by a person
            // and the difference between 25ms and 100ms of notice is nothing
            // against that, while the cost is paid by every live dispatch on a
            // resident server rather than by the conversations alone.
            try? await Task.sleep(for: .milliseconds(100))
            // THREE ANSWERS, and collapsing them into one exit is the defect
            // this loop cannot afford. A record that is absent or terminal has
            // nothing left to watch. One that could not be read RIGHT NOW is a
            // different fact — the record is renamed into place, so a reader
            // can lose one race, and `superviseSession` tolerates forty
            // consecutive misses for exactly that reason.
            //
            // The first draft exited on the first unreadable read and said the
            // worst it could cost was a caller waiting out its own ceiling.
            // That IS the deadlock: lose one race at second 1, and a wait
            // registered at second 5 sleeps through a question asked at second
            // 60 with nothing left to release it. A watcher whose whole job is
            // to stop that must not stop for the store's ordinary noise.
            let current: DispatchRecord
            do {
                guard let read = try records.record(id) else { return }
                current = read
            } catch {
                unreadable += 1
                guard unreadable < Self.readsBeforeAbandoningAJournal else { return }
                continue
            }
            unreadable = 0
            guard !current.state.isTerminal else { return }

            // SEALED FROM THE RECORD THIS PASS READ, rather than from the one the
            // watch started under. The token is written when the spawn is
            // registered, which can be after this watcher exists — a seal taken
            // once at the start would be `nil` for the life of the watch on
            // exactly the runs that get one.
            guard let pending = journal.sealed(with: current.declarationToken).pending else {
                // Answered, or never asked. The worker is going again, so the
                // bound stops being measured — a person's thinking time is
                // charged only while somebody is actually being waited for.
                released = nil
                asking = nil
                continue
            }
            if released != pending.number {
                released = pending.number
                asking = .now
                // Released here, because a worker stopped on a question is a
                // point at which the dispatch can make no further progress
                // without the caller — which is the sentence `wait` keeps, and
                // the same sentence `superviseSession` releases on when a turn
                // completes.
                release(id)
            }
            // THE ROW'S OWN BOUND, measured from the question and from nothing
            // else, and only where a row declared one. `input_wait_seconds` is
            // already the bound on how long cowork will wait for a person, and
            // reaching for a second number here would be inventing a limit
            // nobody chose for exactly the case the owner said must not have a
            // default. A row that declares none waits for ever, which is what
            // `ask_parent` promises its worker.
            if let inputWait = bounds.inputWait, let asking,
               asking.duration(to: .now) >= inputWait
            {
                // A human is slow, not a hang — the same reading the session's
                // own input bound gives, and the same ending, so a caller that
                // has met one meets the other under the word it already knows.
                _ = await end(id, Self.expired(.inputWait), causing: .timedOut)
                return
            }
        }
    }

    /// How many consecutive unreadable reads a question watcher tolerates.
    ///
    /// The session watcher's number, deliberately, and not a second one chosen
    /// here: both are watching the same store for the same reason, and two
    /// numbers would be two answers to "how much noise is ordinary".
    static var readsBeforeAbandoningAJournal: Int { 40 }

    /// A caller answers the question its worker stopped on.
    ///
    /// **Every refusal happens before a byte moves**, on the rule the journal's
    /// own writes keep: a worker that found half an answer would carry on with
    /// it, and the caller would have been told the call failed.
    ///
    /// Nothing here is durable in the record and nothing needs to be. A turn is
    /// admitted durably because the conversation's numbering has to survive this
    /// process; a question's number is minted by the worker's own journal, which
    /// is on disk already and is the same file both sides read.
    public func answerWorkerQuestion(_ id: DispatchID, answering number: Int,
                                     with message: String)
        -> Result<WorkerQuestion, QuestionRefusal>
    {
        guard let current = try? records.record(id) else {
            return .failure(.noJournal(id))
        }
        guard !current.state.isTerminal else {
            return .failure(.workerHasGone(id, state: current.state))
        }
        guard let journal = workerJournal(of: current) else {
            return .failure(.noJournal(id))
        }
        // SEALED, so a caller cannot be made to answer a question its worker
        // never asked — and so an answer cannot be written under a number that
        // belongs to somebody else's writing into this directory.
        guard let pending = journal.pending else {
            return .failure(.notAsking(id))
        }
        guard pending.number == number else {
            return .failure(.noSuchQuestion(named: number, outstanding: pending.number))
        }
        do {
            try journal.answer(message, to: number)
        } catch {
            // Handed straight back. The journal refuses in this door's own
            // vocabulary, so wrapping it would flatten an oversized answer —
            // the caller's own mistake, with a number they can act on — into
            // "cowork could not write", which is nobody's.
            return .failure(error)
        }
        return .success(pending)
    }
}
