/// What cowork durably knows about a dispatch. It exists before the identifier
/// is returned and before anything is spawned, so a crash in that window
/// leaves a record to reconcile rather than work nobody can account for
/// (ADR 021).
public struct DispatchRecord: Equatable, Sendable {
    /// `internal(set)` for exactly one caller: `Registry.admit`, re-minting after
    /// a reserved directory turned out to be taken (ADR 021 clause 3). Read-only
    /// to everything outside this module, because an identifier a caller could
    /// change is not one anybody can name a dispatch by.
    public internal(set) var id: DispatchID
    public let backend: String
    public let task: String
    /// Where the worker was put before `exec`, and nothing further: the
    /// executable may `chdir` afterwards and cowork has no reach past `exec`.
    /// `nil` says cowork applied no directory-changing action — a choice
    /// somebody made, never an absence.
    public let workspace: ResolvedWorkspace?
    public private(set) var state: DispatchState
    /// How it ended, once it has. `nil` while it is still running.
    public private(set) var verdict: Verdict?
    /// What the worker said, once it has finished saying it. `nil` while
    /// running — which is not the same as having said nothing, and a caller
    /// polling a live dispatch has to be able to tell those apart.
    public private(set) var output: RetainedOutput?
    /// Usage evidence a transport reported. `nil` means no observation was
    /// recorded, which is distinct from an observed `not_reported` result.
    public private(set) var usage: UsageEvidence?
    /// Whether cowork established that this dispatch left nothing running.
    /// Never inferred from the verdict: a dispatch can end cleanly and still
    /// leave a grandchild holding a pipe.
    public private(set) var containment: Containment
    /// Whether the worker's stream was seen to end. `unknown` until something
    /// watched for it, which is not the same as watching and seeing it stop
    /// short (ADR 018 clause 17).
    public private(set) var sawEOF: SawEOF
    /// Whether the evidence that arrives after the ending has been written
    /// down. It never disappears behind the terminal verdict, because a
    /// settled record and a settled dispatch are different claims.
    public private(set) var settlement: Settlement
    /// Which write these bytes came from. The store mints it on every
    /// successful install, so a claimant holding an older snapshot can be told
    /// it is stale rather than allowed to write over what replaced it.
    public private(set) var generation: Generation
    /// Which process is answerable for this dispatch (ADR 018 clause 15).
    /// `nil` is unowned — a record written before leases existed — and never a
    /// licence to guess who wrote it, because the process that did may still be
    /// running the worker.
    public private(set) var owner: Epoch?
    /// The parent and root cowork derived when this dispatch was admitted
    /// (ADR 015), frozen for the record's whole life.
    ///
    /// `nil` means the record was written before lineage existed. It is never
    /// a licence to reconstruct or guess attribution after the fact.
    public let lineage: Lineage?
    /// The conversation this dispatch is holding, if it is holding one. `nil`
    /// for every one-shot dispatch, which has no turns to report — a build that
    /// gave each of them a turn number would be inventing a conversation nobody
    /// had.
    public private(set) var session: LiveSession?
    /// Where this dispatch's retained output is in its one life.
    ///
    /// `nil` for a record written by a build that captured nothing — which is
    /// emphatically not the same as a channel that said nothing, and a reader
    /// that flattened them would invent an end-of-file and a zero byte count
    /// for a run nobody watched.
    public private(set) var capture: CaptureState?
    /// The standing prose this dispatch was given, and every stage of carrying
    /// it that cowork OBSERVED. `nil` for a dispatch nobody handed any.
    ///
    /// Durable from admission, because the carrier outlives the process that
    /// wrote it: a station SIGKILLed between writing the file and settling
    /// leaves prose on disk, and an orphan nobody can identify is one no later
    /// station may safely remove.
    public private(set) var standing: StandingEvidence?
    /// What this dispatch froze about continuing: the identity of what is about
    /// to run, the predecessor it was built from if it was built from one, and
    /// whether a handle issued here may ever be witnessed. `nil` for a row that
    /// declares no continuation mechanism, and for every model dispatch.
    ///
    /// Frozen at birth for the reason the session driver is: what issued a
    /// handle has to be readable by a later process holding nothing but the
    /// file, and a configuration reload must not change what a settled dispatch
    /// says it ran under.
    ///
    /// **Nothing is ever written back into it.** The handle this dispatch
    /// ISSUED and the verdict about the one it was GIVEN are read out of the
    /// transcript that settled, so a follow-up reopens nothing and a settled
    /// record is not rewritten (ADR 018).
    public private(set) var continuation: ContinuationEvidence?
    /// The handle this dispatch's worker ISSUED, read off its stdout as the
    /// bytes streamed past and written down with the evidence for its ending.
    ///
    /// **A field rather than a derivation, because the derivation lost.** The
    /// handle used to be read only from the retained transcript — the last two
    /// thousand bytes of the last mebibyte of the stream — so a backend that
    /// prints its handle once, on its first line, left nothing to read by the
    /// time anybody looked. Measured 2026-09-02: not one of 187 codex-family
    /// records on the user's disk had ever captured one, and every `resume`
    /// against them was refused for a handle the worker had genuinely issued.
    ///
    /// Written ONCE, with the settlement, and never afterwards: it is evidence
    /// about a run that has ended, and a record that could be amended later to
    /// say it issued a handle would be an ending revised by evidence
    /// (ADR 018 clause 5).
    ///
    /// `nil` is a record sealed before anything looked — most of the store —
    /// and also a run that issued nothing. `ContinuationHandle.read` tells the
    /// two apart the only way anyone can: by asking the transcript as well.
    public private(set) var continuationHandle: String?
    /// WHAT THE WORKER SAID IT PRODUCED, off the statement it wrote through the
    /// declaration channel.
    ///
    /// **The record had nowhere to put this, and that was the gap.** A parent
    /// got a state, a verdict and a wall of transcript, and had to read prose to
    /// learn what was made. Prose is exactly what the declaration channel exists
    /// to stop being load-bearing (ADR 026 clause 3), so a structured statement
    /// whose most useful half was still prose was half a channel.
    ///
    /// It lives HERE rather than in the channel because the channel is removed
    /// when the dispatch settles — a declaration is evidence for one run, and a
    /// leftover file is a statement waiting to be read as some later dispatch's.
    /// A later cowork holding nothing but `record.json` is the reader this is
    /// for, which is the same reason `verdictRule` and `outputKind` are frozen
    /// here for a detached run.
    ///
    /// Written ONCE, with the settlement, and never afterwards: it is evidence
    /// about a run that has ended, and a record that could be amended later to
    /// say it produced something else would be an ending revised by evidence
    /// (ADR 018 clause 5).
    ///
    /// EMPTY is both "this worker produced nothing", which is a real answer, and
    /// "these bytes predate the field", which is history. They are deliberately
    /// not told apart: the field did not exist, so no record could have carried
    /// one, and a reader that distinguished them would be reporting on a
    /// question nobody was asked.
    public private(set) var deliverables: [WorkerDeclaration.Deliverable]
    /// HOW HARD this dispatch was told to think, when a caller said.
    ///
    /// Beside the route rather than inside it, because the route says which
    /// worker runs and this qualifies a run whose worker is already chosen —
    /// and because the route is versioned bytes every reader already agrees
    /// about, while this is an optional field an older reader ignores.
    ///
    /// `nil` is a dispatch that named none, which is every record written
    /// before this existed and every row that takes no effort.
    public private(set) var effort: String?
    /// WHICH TOOL SERVERS this dispatch's worker was given, in the order the
    /// caller named them.
    ///
    /// NAMES, and — where the caller pointed one at its own project — the
    /// environment values it asked be MERGED over the declaration's. What a
    /// server IS still lives only in the owner's own `[mcp.<name>]` table: no
    /// command and no argument array is ever written here, because a record that
    /// carried those would be a second place a server could be defined — readable
    /// by anything that reads records, and one edit away from being a place a
    /// server could be REdefined.
    ///
    /// An override is not that, and the difference is what makes it safe to
    /// store. It cannot say what runs; it re-meets `ChildEnvironment.notAdmitting`
    /// every time this record is resolved, including on resume; and it is bounded
    /// where it arrives, because it is worker-supplied text flowing into every
    /// later reader. Storing it is what keeps a RESUME honest: a follow-up
    /// re-resolves from this field, and a predecessor's project silently lost
    /// between turns is exactly the quiet failure this feature refuses
    /// everywhere else.
    ///
    /// Beside `effort` and for the same reason: it qualifies a run whose worker
    /// is already chosen, and it is an optional field an older reader ignores.
    /// Empty is a dispatch that named none, which is every record written before
    /// this existed.
    public private(set) var toolServers: [ToolServerRequest]
    /// WHICH ROUTE this dispatch took and WHICH MODEL it ran, decided once at
    /// dispatch and never derived again.
    ///
    /// Frozen at birth beside the continuation fingerprint and for the same
    /// reason: a later process holding nothing but the file has to be able to
    /// say what ran. Re-splitting the stored `backend` name would be
    /// reconstruction, and reconstruction can disagree with what actually ran —
    /// `zen/big-pickle` re-split gives *a* model, and a route read back gives
    /// THE model.
    ///
    /// `.exactCLI` is the standing answer, because it is what every dispatch to
    /// a plain row is and what a record built without one means: a name that
    /// matched a row whole, and no model.
    public private(set) var route: DispatchRoute
    /// Whether COWORK created this dispatch's directory (ADR 027 clause 1).
    /// Birth-frozen beside the workspace it qualifies: a caller grant and a
    /// provisioned directory carry the same resolved workspace shape, and only
    /// this says which one may ever be reclaimed.
    public let provisioned: Bool
    /// The teardown the caller declared, argv and endings both, birth-frozen
    /// (ADR 027 clauses 3 and 4). `nil` is the opt-out: no teardown, ever, and
    /// the directory accumulating is the caller's stated choice.
    public let teardown: TeardownDeclaration?
    /// Whether a spawn was ever registered for this dispatch. Written in the
    /// same install `spawned()` already performs, so it costs no extra write —
    /// and it is what entitles the startup pass to roll a stranded directory
    /// back: a record that never says so is a directory nobody may guess about.
    public private(set) var everSpawned: Bool
    /// What HAPPENED about teardown, once something did (ADR 027 clause 8).
    /// `nil` until then — a gate that held the directory writes nothing,
    /// because nothing happened.
    public private(set) var teardownFact: TeardownFact?
    /// The digest of the configuration snapshot that ADMITTED this dispatch
    /// (ADR 005 clause 8), decided once at admission and never re-derived.
    ///
    /// The same word `capabilities` and `hands` already open with, from the one
    /// derivation in `Capabilities.snapshotRevision(of:)` — two answers from
    /// one configuration disagreeing about which snapshot it is would be a lie,
    /// and a caller comparing a finished dispatch against the snapshot a server
    /// is holding now has to be comparing like with like. Credential
    /// REFERENCES only ever reach that derivation, never values.
    ///
    /// Birth-frozen beside the lineage and for the reason the continuation
    /// fingerprint is: this is evidence about an admission that already
    /// happened, not a report of what the server is holding. A build that
    /// re-derived it at read time would answer *"was this admitted under the
    /// file I am looking at?"* with *"yes"* for ever.
    ///
    /// `nil` is a record whose writer had none — every dispatch on every disk
    /// from before this existed. Optional here and REQUIRED at the durable
    /// layer above `versionThatCarriesASnapshotRevision`, which is where "each
    /// record stores the digest" can actually be enforced against bytes.
    public let configurationSnapshotRevision: String?
    /// WHICH TEMPLATE produced this dispatch, birth-frozen (ADR 013 clause 6).
    ///
    /// `nil` is an ordinary dispatch — one nobody started through a role tool —
    /// and every record written before roles existed. Never a licence to guess:
    /// a reader that inferred a role from a task's shape would be
    /// reconstructing attribution after the fact, which is the thing the digest
    /// exists to make unnecessary.
    public let role: RoleProvenance?
    /// WHAT THIS DISPATCH IS FOR, in the words of whoever handed the work over.
    ///
    /// Five words for a person watching a panel — "chasing the token bug" — and
    /// never a summary cowork wrote. A derived one churns: the same dispatch
    /// gets a different label every time something re-reads the task, and a
    /// label that moves is worse than none for the one job it has, which is
    /// being recognised at a glance.
    ///
    /// Birth-frozen, because it names the work that was handed over and not the
    /// work as it turned out. Carried whole, never trimmed to fit: a reader
    /// deciding how much of it to show can see the whole thing and decide.
    ///
    /// `nil` is a record written before intents existed. Optional here and
    /// REQUIRED at the tool surface, which is where "every dispatch says what it
    /// is for" can be enforced against a caller rather than against history.
    public let intent: String?

    /// Human grouping labels chosen when the worker was dispatched.
    ///
    /// Tags say which workers belong together; they do not decide routing,
    /// execution, or lifecycle. They are birth-frozen alongside the task and
    /// intent so every later reader sees the same grouping the caller chose.
    /// An empty list is the honest reading of a dispatch created before tags
    /// existed, or of one that needed no group at all.
    public let tags: [String]

    /// What the accepting cowork process observed about its launcher at this
    /// record's birth. `nil` says the kernel could not provide cowork's own
    /// row; it is never reconstructed later.
    public let origin: DispatchOrigin?

    /// Whether this dispatch's worker outlives the process that started it.
    ///
    /// Birth-frozen beside the driver and the route, and for their reason: the
    /// answer was resolved once, from the three configuration layers plus what
    /// the caller asked, and re-deriving it later would consult whatever the
    /// file says then. A worker was detached or it was not, and only the record
    /// can say which for a process that was not there.
    ///
    /// ABSENT reads as `attached` at every version, and that is history rather
    /// than damage: every record ever written before this field existed
    /// describes a worker that died with its parent, which is exactly what the
    /// word says.
    public private(set) var attachment: WorkerAttachment

    /// The worker this record is answerable for, or `nil` when nobody has
    /// written one down.
    ///
    /// Every dispatch that spawned records one, attached or detached. Until
    /// 2026-09-03 only a detached one did, on the belief that an attached
    /// worker's identity had a better home than a file: the live guardian
    /// holding it. The guardian dies with its process; a quiet worker does not,
    /// and three ran on for an hour under launchd with records that named
    /// nobody, so no cowork could stop them. The pair — pid and start time —
    /// is what a later cowork needs to find a worker safely, whichever way it
    /// was started.
    public private(set) var worker: RecordedWorker?

    /// The absolute second this run's ceiling passes, or `nil` for a run that
    /// has none.
    ///
    /// **Wall clock, and the only place in this record that is.** Every bound
    /// inside a live process is a `ContinuousClock.Instant`, which is the right
    /// choice there — it does not move when somebody changes the system time —
    /// and it is meaningless in another process, because its epoch is this boot
    /// and this process's reading of it. A ceiling a later cowork has to enforce
    /// has to be expressed in something two processes can both read.
    ///
    /// The cost is stated rather than hidden: a machine whose clock steps takes
    /// the ceiling with it. That is the same best-effort a sealed transcript's
    /// age already runs under, and the alternative was no ceiling at all for a
    /// worker whose parent died.
    public private(set) var deadline: Int?

    /// Which reviewed verdict rule decides this run's ending, and how its answer
    /// is read out of what it printed — as the row declared them at this
    /// dispatch's birth.
    ///
    /// **Only a DETACHED record carries them, and only because a later process
    /// has to judge without them otherwise.** For every attached run these are
    /// frozen on the guardian at launch, which is the right place: the guardian
    /// dies with the run and so does the question. An adopted run has no such
    /// guardian, and the alternatives are both wrong — reading the rule out of
    /// THIS process's configuration would judge a worker by a file that may have
    /// changed or may not hold the row at all, and defaulting to `exit_code`
    /// would silently mis-verdict every `declared_result` row, reporting a
    /// worker that declared a failure as a success because the shell exited 0.
    ///
    /// ABSENT is `exit_code` and `raw`, which is what every record written
    /// before this existed ran under and what an attached record still says
    /// nothing about.
    public private(set) var verdictRule: Descriptor.VerdictRule?
    public private(set) var outputKind: Descriptor.Output?

    /// The secret this run's declaration channel and worker journal are sealed
    /// with, for EVERY run that got a channel.
    ///
    /// **It was a detached run's alone until 2026-09-03**, when the spawn
    /// registration began writing it for both (`Dispatcher`, at `noteWorker`),
    /// and this doc said otherwise for a day. Two things need it and they need
    /// it for different reasons:
    ///
    /// **Without it an adopted `declared_result` worker is judged by its exit
    /// code**, which is the silent wrong answer this whole rule exists to
    /// prevent: a worker that declared `failed` and exited zero would settle
    /// `succeeded`. The channel verifies the token before it will believe a
    /// statement, so a later process holding only the record cannot read one
    /// without it.
    ///
    /// **And without it a parent cannot tell its own worker's words from
    /// anybody's.** The journal lives at `<root>/<id>/worker`, which is
    /// guessable, so what makes a message or a question this dispatch's is the
    /// token in the line — checked against this field by every reader
    /// (`WorkerJournal`). A record naming none reads its journal unchecked,
    /// which is what such runs always did.
    ///
    /// What the token IS worth is worth saying exactly, because it is less than
    /// it looks: it tells this dispatch's statement from a leftover channel or a
    /// worker that wrote to the wrong path. It is NOT a defence against a
    /// hostile sibling — every worker here runs as the same user, so a token in
    /// a file is a bearer token any of them can read — and writing it into the
    /// record changes nothing about that, because an attacker who can read the
    /// record already owns the store outright.
    public private(set) var declarationToken: String?

    /// The NAME of the credential a detached run was launched with, as the
    /// row spells it — `env:NAME` — and never its value.
    ///
    /// Frozen for a detached run alone, beside `verdictRule`, and for the same
    /// reason: the cowork that seals the run is usually not the one that
    /// launched it, and a sealer that resolved nothing has nothing to redact
    /// with. The next cowork resolves this reference through its own
    /// credential file and environment and redacts what it finds. A record
    /// that names no credential seals unredacted, which is what it ran under.
    public private(set) var credentialReference: String?

    /// The store version whose records name what the dispatch is for. Bumped in
    /// the same commit that adds the field, on the rule every version before it
    /// states: a field added without moving the version leaves nothing able to
    /// tell an old record from a broken new one.
    ///
    /// Its absence makes NO demand at any version. A record from before this
    /// existed has no intent and never will, and there is no reading of that
    /// absence which could be damage — the demand that every dispatch carry one
    /// lives at the tool, where the caller is.
    public static let versionThatCarriesAnIntent = 9

    /// The store version whose records may carry caller-chosen worker tags.
    ///
    /// A tagless record remains a legitimate ungrouped dispatch, so absence is
    /// history rather than damage. A record that also carries the required
    /// snapshot revision stamps this version when it writes tags; an older
    /// unsnapshotted record stays at its truthful pre-snapshot version while
    /// still reading the optional metadata.
    public static let versionThatCarriesTags = 10

    /// The store version whose records carry a dispatch origin observation.
    /// Absence below this version is history; absence at or above it is damage.
    public static let versionThatCarriesOrigin = versionThatCarriesTags + 1

    /// The store version whose records name the role that composed them.
    /// Bumped in the same commit that adds the field, on the rule every version
    /// before it states: a field added without moving the version leaves
    /// nothing able to tell an old record from a broken new one.
    ///
    /// Its absence makes NO demand at any version, unlike the snapshot
    /// revision's. An absent role means "no role", which is exactly what it
    /// meant on every record ever written, so there is no reading of absence
    /// that could be damage.
    public static let versionThatCarriesARole = 8

    /// The store version whose records name the configuration snapshot that
    /// authorised them. Bumped in the same commit that added the field, on the
    /// rule `versionThatCarriesAModelRoute` and `versionThatCarriesATeardown`
    /// both state: a field added without moving the version leaves nothing able
    /// to tell an old record from a broken new one. Absence below this version
    /// is HISTORY and reads as it always did; absence at or above it is DAMAGE
    /// and is refused, because an invented revision is a claim about what
    /// authorised a dispatch, made up by its reader.
    public static let versionThatCarriesASnapshotRevision = 7

    /// A record is born QUEUED: it exists, and nothing has the task yet
    /// (ADR 018 clause 1). There is no way to construct one that has already
    /// ended, because an ending is something a store commits rather than
    /// something a caller asserts — that is what makes "the first ending wins"
    /// a rule and not a convention.
    ///
    /// `session` is the driver a caller asked for a conversation under, FROZEN
    /// at birth. It is here rather than attached later because a record that
    /// existed for a moment without it is a record a reader could catch and
    /// report as one-shot — and because a second write before the launch would
    /// be a second chance for the file to have changed underneath it.
    public init(id: DispatchID, backend: String, task: String,
                workspace: ResolvedWorkspace?, session: LiveSession? = nil,
                capture: CaptureState? = .active, standing: StandingEvidence? = nil,
                continuation: ContinuationEvidence? = nil,
                effort: String? = nil,
                toolServers: [ToolServerRequest] = [],
                route: DispatchRoute = .exactCLI,
                provisioned: Bool = false,
                teardown: TeardownDeclaration? = nil,
                lineage: Lineage? = nil,
                configurationSnapshotRevision: String? = nil,
                role: RoleProvenance? = nil,
                intent: String? = nil,
                tags: [String] = [],
                origin: DispatchOrigin? = nil,
                attachment: WorkerAttachment = .attached,
                /// The row's rules, frozen here for a DETACHED run alone — see
                /// `verdictRule`. `nil` on every attached record, which judges
                /// through the guardian that holds it.
                verdictRule: Descriptor.VerdictRule? = nil,
                outputKind: Descriptor.Output? = nil,
                declarationToken: String? = nil,
                credentialReference: String? = nil) {
        self.attachment = attachment
        // Nothing has been spawned, so there is no worker to name and no
        // ceiling anchored to one. Both arrive with the spawn, from the process
        // that made it, and never before — a pid written at admission would name
        // a process that does not exist.
        self.worker = nil
        self.deadline = nil
        self.verdictRule = verdictRule
        self.outputKind = outputKind
        self.declarationToken = declarationToken
        self.credentialReference = credentialReference
        self.origin = origin
        self.tags = tags
        self.intent = intent
        self.role = role
        self.configurationSnapshotRevision = configurationSnapshotRevision
        self.route = route
        self.provisioned = provisioned
        self.teardown = teardown
        // Nothing has been spawned and nothing has happened about teardown;
        // both are observations, and a record is born having made none.
        self.everSpawned = false
        self.teardownFact = nil
        self.capture = capture
        self.standing = standing
        self.continuation = continuation
        // Nothing has run, so nothing has issued a handle and nothing has been
        // produced. Both arrive with the evidence for the ending and never
        // before it — a record born claiming a deliverable would be cowork
        // reporting work that has not started.
        self.continuationHandle = nil
        self.deliverables = []
        self.effort = (effort?.isEmpty == false) ? effort : nil
        self.toolServers = toolServers
        self.id = id
        self.backend = backend
        self.task = task
        self.workspace = workspace
        // Queued, not running. The record exists; nothing has the task yet
        // (ADR 018 clause 1), and claiming otherwise would make the crash
        // window indistinguishable from a worker that was actually going.
        self.state = .queued
        self.verdict = nil
        // Nothing has looked, nothing has been watched, and nothing has been
        // installed. Each of these says "no observation yet" rather than a
        // reassuring value, because a default that reads as an answer is
        // indistinguishable from one somebody made.
        self.containment = .pending
        self.sawEOF = .unknown
        self.settlement = .pending
        self.generation = Generation(value: 0)
        // Unowned until a store is told whose it is. A record that claimed an
        // owner nobody granted would be reconcilable by whoever guessed the
        // epoch, which is the whole of what the lease refuses.
        self.owner = nil
        // Birth-frozen here: durable encoding and both admission sites carry
        // the attribution the accepting server actually derived.
        self.lineage = lineage
        self.session = session
    }

    // MARK: The conversation

    /// This record, now that the worker has finished a turn and is waiting for
    /// the caller.
    ///
    /// Only a SUCCESSFUL turn arrives here (ADR 018 clause 2), and only from a
    /// live state: a turn result for a dispatch that has already ended is a
    /// stale event from a conversation that is over.
    func awaitingInput(after turn: Int) -> DispatchRecord {
        guard !state.isTerminal, session != nil else { return self }
        var waiting = self
        waiting.state = .awaitingInput
        waiting.session?.currentTurn = turn
        waiting.session?.lastSuccessfulTurn = turn
        // Whatever the last transfer came to has been settled by the worker
        // having acted on it. Leaving `pending` here would report a message the
        // worker demonstrably read as one still on its way.
        if waiting.session?.inputTransfer == .pending {
            waiting.session?.inputTransfer = .complete
        }
        return waiting
    }

    /// This record, now that a reply has been ADMITTED and a new turn minted.
    ///
    /// The claim is durable before any byte moves, which is the whole of what
    /// `reply` acknowledges: `awaiting_input → running` has no truthful state
    /// for "accepted, partly written", so the transfer settles separately and
    /// says `pending` until it does.
    func running(turn: Int) -> DispatchRecord {
        guard state == .awaitingInput, session != nil else { return self }
        var running = self
        running.state = .running
        running.session?.currentTurn = turn
        running.session?.inputTransfer = .pending
        return running
    }

    /// This record, with what became of the bytes of its current turn.
    func transferring(_ settlement: InputTransfer) -> DispatchRecord {
        guard session != nil else { return self }
        var settled = self
        settled.session?.inputTransfer = settlement
        return settled
    }

    /// This record, admitting that nobody is left to say what became of the
    /// bytes of its current turn.
    ///
    /// Only a transfer still `pending` moves: one already settled is a fact
    /// somebody established, and overwriting it with uncertainty would throw
    /// away evidence to look cautious.
    func forgettingAnUnsettledTransfer() -> DispatchRecord {
        guard session?.inputTransfer == .pending else { return self }
        return transferring(.uncertain)
    }

    /// This record with the capture state a store rebuilt from disk put back,
    /// which for a record written before capture existed is none at all.
    /// Asserts nothing — a decoder putting back what was written.
    func carrying(capture: CaptureState?) -> DispatchRecord {
        var carrying = self
        carrying.capture = capture
        return carrying
    }

    /// This record naming the worker a later process will have to find, and the
    /// absolute second its ceiling passes.
    ///
    /// Written once, by the process that made the spawn, from what the spawn
    /// itself witnessed. A worker already gone by the time its start time could
    /// be read leaves NOTHING here rather than a pid on its own: half a pair is
    /// not an identity, and a later cowork acting on the number alone is the
    /// reuse kill this whole mechanism exists to prevent.
    ///
    /// `deadline` is absent for a row that declared no ceiling, and absent means
    /// no ceiling — never a distant one.
    func observing(_ worker: RecordedWorker?, deadline: Int?,
                   declarationToken: String? = nil) -> DispatchRecord {
        var observing = self
        observing.worker = worker
        observing.deadline = deadline
        // Kept where one already is, rather than cleared: this write happens at
        // the spawn and again at every adoption, and an adopter that passed
        // nothing must not take away the secret the run's own statement is
        // sealed with.
        observing.declarationToken = declarationToken ?? observing.declarationToken
        return observing
    }

    /// This record with what a store rebuilt from disk put back about how its
    /// worker was held. Asserts nothing — a decoder putting back what was
    /// written, and `attached` for bytes that named nothing.
    func carrying(attachment: WorkerAttachment, worker: RecordedWorker?,
                  deadline: Int?, verdictRule: Descriptor.VerdictRule?,
                  outputKind: Descriptor.Output?,
                  declarationToken: String?,
                  credentialReference: String? = nil) -> DispatchRecord {
        var carrying = self
        carrying.attachment = attachment
        carrying.worker = worker
        carrying.deadline = deadline
        carrying.verdictRule = verdictRule
        carrying.outputKind = outputKind
        carrying.declarationToken = declarationToken
        carrying.credentialReference = credentialReference
        return carrying
    }

    /// This record with usage evidence put back — by a decoder that rebuilt it
    /// from disk, or by the settlement that observed it.
    ///
    /// `nil` is a fact of its own: no observation was recorded. That is
    /// distinct from an observed `not_reported` result, and a decoder that
    /// collapsed the two would invent an assertion nobody made for every
    /// record written before usage evidence existed.
    func carrying(usage: UsageEvidence?) -> DispatchRecord {
        var carrying = self
        carrying.usage = usage
        return carrying
    }

    /// This record, now that its capture has reached the state it will keep.
    ///
    /// Its own transition rather than a field on `settling`, because the two
    /// answer different questions and one of them can fail while the other
    /// succeeds: a seal that could not be written may change only this, and it
    /// may never delay, erase or rewrite a verdict that already committed.
    func capturing(_ capture: CaptureState) -> DispatchRecord {
        var capturing = self
        capturing.capture = capture
        return capturing
    }

    /// This record, now that the carrier has been claimed and the argv that
    /// points at it has been built.
    ///
    /// Its own transition rather than a field on the birth record, because the
    /// two are known at different moments and only one of them can fail: the
    /// prose and its size are the caller's, and the carrier is a claim on the
    /// filesystem that may be refused.
    func standingCarried(_ claim: StandingEvidence.Claim?,
                         offeredAs carriage: StandingEvidence.Carriage?) -> DispatchRecord {
        guard let standing else { return self }
        var carried = self
        carried.standing = standing.carried(claim, offeredAs: carriage)
        return carried
    }

    /// This record, with what somebody OBSERVED when the carrier was taken
    /// away. Never assumed in either direction — the whole point of the word.
    func standingCleanedUp(_ cleanup: StandingEvidence.Cleanup) -> DispatchRecord {
        guard let standing else { return self }
        var settled = self
        settled.standing = standing.cleanedUp(cleanup)
        return settled
    }

    /// This record with the standing evidence a store rebuilt from disk put
    /// back. Asserts nothing — a decoder putting back what was written.
    func carrying(standing: StandingEvidence?) -> DispatchRecord {
        var carrying = self
        carrying.standing = standing
        return carrying
    }

    /// This record with the continuation evidence a store rebuilt from disk put
    /// back. Asserts nothing — a decoder putting back what was written.
    func carrying(continuation: ContinuationEvidence?) -> DispatchRecord {
        var carrying = self
        carrying.continuation = continuation
        return carrying
    }

    /// This record carrying the handle its worker issued — put back by a
    /// decoder reading the disk, or written down by the settlement that
    /// captured it.
    ///
    /// One transition for both, on the `carrying(usage:)` pattern and for its
    /// reason: neither asserts anything, and a second spelling would be a
    /// second place for the rule to be wrong. An empty string is stored as
    /// `nil` — a worker that printed `""` issued no handle, and a record that
    /// kept the empty string would send an empty operand to the next resume.
    func carrying(continuationHandle handle: String?) -> DispatchRecord {
        var carrying = self
        carrying.continuationHandle = (handle?.isEmpty == false) ? handle : nil
        return carrying
    }

    /// This record carrying what its worker reported producing — put back by a
    /// decoder reading the disk, or written down by the settlement that read the
    /// statement.
    ///
    /// One transition for both, on the `carrying(continuationHandle:)` pattern
    /// and for its reason: neither asserts anything, and a second spelling would
    /// be a second place for the rule to be wrong.
    func carrying(deliverables: [WorkerDeclaration.Deliverable]) -> DispatchRecord {
        var carrying = self
        carrying.deliverables = deliverables
        return carrying
    }

    /// This record with the route a store read off the disk put back. Asserts
    /// nothing — a decoder putting back what was written, including the
    /// `unrecorded` that says these bytes predate routes.
    func carrying(route: DispatchRoute) -> DispatchRecord {
        var carrying = self
        carrying.route = route
        return carrying
    }

    /// This record with the conversation a store rebuilt from disk put back.
    /// Asserts nothing — a decoder putting back what was written.
    func carrying(session: LiveSession?) -> DispatchRecord {
        var carrying = self
        carrying.session = session
        return carrying
    }

    /// A live state put back exactly as it was written down.
    ///
    /// A decoder's tool and nobody else's, which is why it takes the state
    /// rather than being one of the transitions above: those enforce a graph,
    /// and a rebuild is not a transition — it is bytes being believed.
    func restored(state: DispatchState) -> DispatchRecord {
        var restored = self
        restored.state = state
        return restored
    }

    /// This record, now that a launch has been authorised and nobody yet knows
    /// what it produced (ADR 018 clause 14).
    ///
    /// Only from `queued`. A second authorisation over a dispatch already
    /// launching would be a second spawn nobody is holding the identity of, and
    /// for an argv backend it would disclose the task twice.
    func launching() -> DispatchRecord {
        guard state == .queued else { return self }
        var launching = self
        launching.state = .launching
        return launching
    }

    /// This record, now that something has been handed the task.
    ///
    /// One-way, and only from `queued`. A running dispatch that could be
    /// rewound would let a retry offer work a worker already has; a settled one
    /// that could be reopened would break the rule that the first ending wins.
    func started() -> DispatchRecord {
        guard state == .queued else { return self }
        var started = self
        started.state = .running
        return started
    }

    /// This record, now that the spawn it authorised has been registered.
    ///
    /// Only from `launching`, which is what makes it the end of the launch
    /// window rather than a second way to start a dispatch: cowork now knows a
    /// process holds the task, so the uncertainty `launching` carried is over.
    /// From `queued` it does nothing, because a registration nobody authorised
    /// is a spawn this registry never permitted.
    func spawned() -> DispatchRecord {
        guard state == .launching else { return self }
        var spawned = self
        spawned.state = .running
        // The spawn fact rides the install this transition already pays for —
        // zero extra IO (risk R3). It is what entitles a later startup to tell
        // a stranded never-spawned directory from one whose worker ran.
        spawned.everSpawned = true
        return spawned
    }

    /// This record, ended. Used only by a store that has already established
    /// under its own lock that this is the ending that won.
    ///
    /// A transfer still in flight is settled HERE, riding along with the
    /// terminal claim rather than becoming a write of its own — which is what
    /// the design asked for, and it has to be here because there is nowhere
    /// later. The writer is abandoned as the worker is contained, so anything
    /// it records afterwards is unreachable, and a record left `pending` for
    /// ever tells a reader a message is still on its way to a worker that has
    /// been gone for hours.
    ///
    /// `uncertain` and never something firmer: nothing observed whether the
    /// worker received it, `complete` would vouch for a delivery nobody saw and
    /// `fault` would throw away one that may well have happened. A transfer
    /// already settled — the `fault` an ending was claimed FOR, most of all —
    /// crosses untouched.
    func settled(as verdict: Verdict, with output: RetainedOutput? = nil) -> DispatchRecord {
        var settled = forgettingAnUnsettledTransfer()
        settled.state = verdict.state
        settled.verdict = verdict
        settled.output = output
        // An ending that arrives with the whole answer has nothing left to
        // settle. One that arrives without it usually has something still
        // draining — a cancelled worker has generally said something already —
        // so this stays pending until the evidence turns up rather than
        // claiming an emptiness nobody waited for.
        settled.settlement = output == nil ? .pending : .complete
        return settled
    }

    /// This record at the generation the store is about to install it under.
    ///
    /// The store's count and not the record's own: generations are minted by
    /// whoever writes the bytes, so nothing a caller hands in can choose one.
    func installed(as generation: Generation) -> DispatchRecord {
        var installed = self
        installed.generation = generation
        return installed
    }

    /// This record with the evidence that arrived after its ending: what the
    /// worker said, whether its stream ended, and what containment found.
    ///
    /// The verdict is not touched, deliberately. Evidence explains an ending;
    /// it never revises one, and a settlement that could rewrite the verdict
    /// would undo the rule that the first ending wins (ADR 018 clause 5).
    func settling(_ output: RetainedOutput?, containment: Containment,
                  sawEOF: SawEOF) -> DispatchRecord {
        var settling = self
        settling.output = output
        settling.containment = containment
        settling.sawEOF = sawEOF
        settling.settlement = .complete
        return settling
    }

    /// This record, with the fact that the evidence for its ending will not be
    /// arriving.
    ///
    /// The verdict, and whatever the worker already managed to say, cross
    /// untouched. A settlement that failed says nothing about the ending that
    /// won, and blanking the output here would destroy the very evidence this
    /// state exists to account for (ADR 018 clause 17).
    func settlementFailed() -> DispatchRecord {
        var failed = self
        failed.settlement = .persistenceFault
        return failed
    }

    /// This record, with its settlement qualified by what a reader can PROVE
    /// about the write that made it.
    ///
    /// Joined on at the moment somebody reads, and never written back. A
    /// record's bytes are chosen before its directory flush is attempted, so a
    /// durability field inside them lies whichever way it is filled in —
    /// commitment is attested from outside the record, and this is that
    /// attestation meeting the settlement it qualifies (ADR 018 clause 17).
    func settlementUnproven() -> DispatchRecord {
        var unproven = self
        unproven.settlement = .persistenceUncertain
        return unproven
    }

    /// This record, answerable to the epoch that holds it.
    ///
    /// `nil` leaves the owner exactly as it was, because a caller that said
    /// nothing about ownership has not said the record is unowned. Wiping it
    /// here would let any ordinary write hand a live dispatch to the next
    /// process that came looking for unclaimed work.
    /// This record, under another minted identifier.
    ///
    /// Only for a retry after the first identifier's directory turned out to
    /// exist. Nothing else about the record moves: it is the same queued
    /// dispatch, being written down under a name that is free.
    func identified(as fresh: DispatchID) -> DispatchRecord {
        var renamed = self
        renamed.id = fresh
        return renamed
    }

    func owned(by epoch: Epoch?) -> DispatchRecord {
        guard let epoch else { return self }
        var owned = self
        owned.owner = epoch
        return owned
    }

    /// This record, with what HAPPENED about its teardown (ADR 027 clause 8).
    ///
    /// Its own transition on the `capturing`/`standingCleanedUp` pattern, and
    /// for their reason: the fact is only ever known after the ending has
    /// committed, and it may never delay, erase or rewrite the verdict,
    /// containment or settlement that already stand — structurally, it touches
    /// this field and no other.
    func notingTeardown(_ fact: TeardownFact) -> DispatchRecord {
        var noting = self
        noting.teardownFact = fact
        return noting
    }

    /// This record with the spawn fact a store rebuilt from disk put back, or
    /// installed alongside `spawned()`. Asserts nothing on the decode path —
    /// a decoder putting back what was written.
    func carrying(everSpawned: Bool, teardownFact: TeardownFact?) -> DispatchRecord {
        var carrying = self
        carrying.everSpawned = everSpawned
        carrying.teardownFact = teardownFact
        return carrying
    }

    /// This record with the facts a store rebuilds from disk put back.
    ///
    /// Separate from the transitions above because it asserts nothing — it is
    /// a decoder putting back what was written. None of these facts can be
    /// recomputed from the verdict, and deriving them from it would invent
    /// observations nobody made.
    func carrying(generation: Generation, containment: Containment,
                  sawEOF: SawEOF, settlement: Settlement, owner: Epoch?) -> DispatchRecord {
        var carrying = self
        carrying.generation = generation
        carrying.containment = containment
        carrying.sawEOF = sawEOF
        carrying.settlement = settlement
        carrying.owner = owner
        return carrying
    }
}

/// What a worker said, kept.
///
/// Two channels, not one (ADR 020 clause 2): a worker's progress chatter on
/// stderr and its answer on stdout are different evidence, and flattening them
/// both makes the answer hard to find and invents an interleaving cowork never
/// observed.
public struct RetainedOutput: Equatable, Sendable, Codable {
    public let standardOutput: Transcript
    public let standardError: Transcript

    /// WHICH REVIEWED EXTRACTOR REPLACED THE TRANSCRIPT HERE, or `nil` when
    /// nothing did and these bytes are the worker's as captured.
    ///
    /// **Two tools answered the same question differently and neither said so.**
    /// Measured against the built binary at `ba886c6`, one settled
    /// `stream_json_result` dispatch: `status` served 48 bytes — the extracted
    /// answer — and `output` served 258, the raw stream-json transcript with its
    /// progress lines. `Registry.retainedOutput` replaces what is RETAINED;
    /// `Registry.seal` writes the guardian's RAW capture into the generation the
    /// `output` tool pages from. Both are honest about themselves, and no field
    /// on either surface named the difference — so a caller comparing them had
    /// nothing to tell design from defect.
    ///
    /// They are not made to agree, because agreeing means one of them stops
    /// being served and both are wanted: the raw transcript is the only place
    /// the worker's progress stream survives, and the extracted answer is the
    /// only thing usable as an answer.
    ///
    /// **RECORDED RATHER THAN DERIVED, and that is the load-bearing part.** A
    /// configuration file can change between a dispatch settling and a caller
    /// reading it — a server holds its snapshot for life — so deriving this from
    /// today's descriptor would be describing a past dispatch with a present
    /// file. This is a fact about what cowork DID, and it belongs with the
    /// bytes it describes.
    ///
    /// Optional, so a record written before this field existed decodes to `nil`
    /// and reads as an untouched transcript, which is exactly what it holds.
    public let extractedBy: Descriptor.Output?

    public init(standardOutput: Transcript, standardError: Transcript = Transcript(text: ""),
                extractedBy: Descriptor.Output? = nil) {
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.extractedBy = extractedBy
    }

    /// Whether everything the worker said was kept. Independent of whether the
    /// work succeeded (ADR 020 clause 6) — cowork does not rewrite a verdict
    /// because it could not retain the whole answer.
    public var isComplete: Bool {
        standardOutput.isComplete && standardError.isComplete
    }
}

/// The caller asked for something that cannot be done, and nothing happened.
/// Distinct from a fault: a refusal is about the request (ADR 016 clause 4).
public enum DispatchRecordRefusal: Error, Equatable, Sendable {
    /// Asked to settle a dispatch nobody wrote down.
    case noSuchRecord(DispatchID)
    /// Asked to settle a dispatch that already ended. Carries the ending that
    /// stood, so the losing claimant learns what won rather than merely that it
    /// lost (ADR 018 clause 5).
    case alreadyTerminal(DispatchID, state: DispatchState)
    /// Asked to settle with a verdict that is not an ending. `running` settles
    /// nothing, and accepting it would leave the record open for a later claim
    /// while looking like it had been decided.
    case notAnEnding(DispatchState)
    /// Asked to end a dispatch in a way its current state cannot reach — a
    /// queued dispatch cannot have *succeeded*, because success means a worker
    /// ran and none did (ADR 018 clause 1).
    case illegalEnding(DispatchID, from: DispatchState, to: DispatchState)
    /// Asked to decide the ending of a record another process is still holding.
    /// Carries whose it is, so a caller learns that nothing happened and whose
    /// record it was rather than reading silence as agreement.
    ///
    /// The epoch on a record is a name and never a proof; the owner's lease
    /// refusing to come free is the proof. Without this the lease guarded
    /// reconciliation alone, and cancellation never goes through
    /// reconciliation: a second cowork over one record root committed and
    /// settled an ending for a worker it held no guardian to stop, leaving a
    /// terminal, settled record no later sweep would ever revisit and a worker
    /// nothing would ever account for (ADR 018 clause 15).
    case ownedElsewhere(DispatchID, by: Epoch)
    /// Asked to write a record under an identifier already in use. Identifiers
    /// are minted, never supplied, so this is cowork failing to keep them
    /// unique — and overwriting would erase an ending that had already won.
    case identifierAlreadyUsed(DispatchID)
}

/// Cowork could not do its own job. Never the caller's to correct, and never
/// returned as an acknowledgement (ADR 016 clause 10).
public enum DispatchRecordFault: Error, Equatable, Sendable {
    case cannotWrite(String)
    /// The record is there but cowork cannot make sense of it. Distinct from
    /// an absent record, because "this never happened" and "cowork cannot tell
    /// you what happened" are different answers and only one of them is true.
    case cannotRead(String)
}
