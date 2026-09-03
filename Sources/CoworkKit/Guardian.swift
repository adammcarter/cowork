import Darwin
import Foundation

/// How a child ended, read while it was still un-reaped.
///
/// Three cases rather than two, because two would lie. "It ended" and "it ended
/// AS this" are separate facts — the exit notice carries the first and a wait
/// carries the second — and a wait that cannot answer must not be written down
/// as a clean exit. Absent evidence is never filled in with success (ADR 001
/// clause 7).
public enum ExitStatus: Equatable, Sendable {
    /// Ended on its own account, with this code.
    case exited(code: Int32)
    /// Stopped by a signal, this one. Cowork's own SIGKILL lands here too, so
    /// nothing may read blame off the number alone: whether cowork caused this
    /// is a separate fact that travels beside it.
    case killed(by: Int32)
    /// It ended — something said so — and no wait could describe how.
    case unreported

    /// The number a report carries: the exit code, or the signal that stopped
    /// the worker.
    ///
    /// Negative for `unreported`, because every status a child can really
    /// produce is zero or above. An ending cowork could not read must not come
    /// out indistinguishable from a worker that succeeded.
    public var code: Int32 {
        switch self {
        case let .exited(code): code
        case let .killed(signal): signal
        case .unreported: -1
        }
    }

    /// Whether the worker was stopped rather than finishing.
    public var wasSignalled: Bool {
        if case .killed = self { true } else { false }
    }

    /// The raw wait status a reap returns, decoded.
    ///
    /// The low seven bits hold the signal that stopped it, and only when they
    /// are clear is the next byte an exit code. Reading that byte
    /// unconditionally reports a killed worker as having exited zero.
    init(waitStatus: Int32) {
        let signal = waitStatus & 0x7f
        self = signal == 0 ? .exited(code: (waitStatus >> 8) & 0xff) : .killed(by: signal)
    }

    /// What a wait that did not reap reported.
    init(reported: siginfo_t) {
        switch reported.si_code {
        case CLD_EXITED: self = .exited(code: reported.si_status)
        case CLD_KILLED, CLD_DUMPED: self = .killed(by: reported.si_status)
        default:
            // The wait is armed for endings only, so a code with no ending in
            // it is one cowork has no name for. Naming it anyway would be an
            // invention dressed as an observation.
            self = .unreported
        }
    }
}

/// What the one reap produced, written down so that every later question is
/// answered from the record instead of from another syscall.
///
/// It exists because the identifier stops being cowork's the instant the reap
/// returns. A cancellation arriving after that is still owed an answer, and the
/// only safe answer is what already happened — a fresh look would be aimed at a
/// number some other process may now hold.
//: @use-case:dispatch.containment.a_containment_verdict_never_rewrites_the_workers_outcome
public struct FinalStatus: Equatable, Sendable {
    /// What became of the one-shot task hand-over, settled by the reap.
    ///
    /// Three cases, because two would lie: delivered, demonstrably not
    /// delivered, and nobody can say are different truths, and a conclude
    /// racing the writer thread must be able to say the third rather than
    /// guess either of the first two. The writer's EPIPE used to be discarded
    /// on its own thread, so a worker that exited zero without ever reading
    /// its task was judged a success on a brief it never held (ADR 001
    /// clause 7).
    public enum Delivery: String, Equatable, Sendable {
        /// Every byte of the task reached the pipe whole — or there were no
        /// bytes to send, and the whole of nothing was delivered.
        case complete
        /// The hand-over demonstrably failed: EPIPE, a short write with
        /// nothing draining it, a channel that went away.
        case fault
        /// The run is over and nobody can say. Never dressed up as either
        /// neighbour.
        case undetermined
    }

    /// How the worker ended, as the reap reported it.
    public let exit: ExitStatus
    /// True when cowork stopped this worker because its total ceiling passed,
    /// rather than the worker ending on its own account.
    public let reachedDeadline: Bool
    /// What cowork can honestly say about anything the worker left running.
    /// Earned by the survey the guardian runs between the group kill and the
    /// reap (ADR 022 clauses 7 and 10): `clean` when the declared discovery
    /// mechanisms found no verified survivor, `fault` when an identified
    /// process remains or a required action failed, and `unchecked` only on
    /// the paths where no survey could run.
    public let containment: Containment
    /// Whether both of the worker's streams were seen to end.
    ///
    /// `no` whenever either one did not, never a shrug: a stream still held
    /// open by a grandchild is a transcript that stops short, and calling that
    /// complete would say the worker finished speaking when cowork simply
    /// stopped listening (ADR 020 clause 5). `unknown` is for a run that had no
    /// streams to watch at all.
    public let sawEOF: SawEOF
    /// What the worker left in the channel it was handed.
    ///
    /// Carried out with the reap rather than fetched later by whoever settles
    /// the record, because the channel is readable exactly once: it is removed
    /// with the run, so a reader arriving afterwards finds nothing and would
    /// report every declaring worker as one that said nothing at all. `none`
    /// on a run that was offered no channel, which is the same fact.
    public let declaration: DeclarationChannel.Read
    /// The verified final stream-json object, when this row declared that
    /// verdict rule. Parsed from the frozen raw capture before its text summary
    /// can drop bytes, then carried beside the declaration to settlement.
    public let streamResult: VerifiedStreamJSONResult?
    /// What became of the task hand-over — see `Delivery`.
    public let delivery: Delivery

    /// Written out rather than left to the memberwise one, so `delivery` can
    /// be DEFAULTED on the paths that never ran a hand-over at all:
    /// `undetermined` is the one answer that is true of a run nobody wrote
    /// to. `conclude` passes the writer's settled outcome explicitly.
    init(exit: ExitStatus, reachedDeadline: Bool, containment: Containment,
         sawEOF: SawEOF, declaration: DeclarationChannel.Read,
         streamResult: VerifiedStreamJSONResult? = nil,
         delivery: Delivery = .undetermined) {
        self.exit = exit
        self.reachedDeadline = reachedDeadline
        self.containment = containment
        self.sawEOF = sawEOF
        self.declaration = declaration
        self.streamResult = streamResult
        self.delivery = delivery
    }
}
//: @use-case:end dispatch.containment.a_containment_verdict_never_rewrites_the_workers_outcome

/// One worker, one owner, one reap.
///
/// The pid-reuse defence works only because a single scope runs the whole
/// sequence in order: observe without reaping, kill the group while the zombie
/// still reserves its number, then reap. Split those between two components and
/// the identifier can be freed before the last signal, which then lands on
/// whatever process was given it next.
///
/// **An actor alone does not achieve this.** Actors are re-entrant at their OWN
/// suspension points, so a `terminate()` awaiting its grace period — or a
/// conclude suspended inside its survey — lets an exit notice and every other
/// caller run underneath it and walk toward the same reap. What holds the
/// invariant is the phase below: the group kill and the transition into
/// `verifying` happen in one turn with no suspension between them, and whoever
/// makes that transition is the only path that goes on to reap. Everything
/// else reads the phase and defers to what it finds.
///
/// One is built per dispatch, by the dispatcher, and handed to the registry the
/// moment its worker is registered.
public actor Guardian {
    /// The worker, as the two numbers that must not be confused.
    ///
    /// They are equal — a worker spawned with `POSIX_SPAWN_SETPGROUP` LEADS its
    /// own group — and they are still kept apart, because what they promise
    /// differs: the pid is reaped exactly once, and the group is what gets
    /// signalled. Code that reached for the wrong one would still compile and
    /// would still mostly work.
    public struct Identity: Equatable, Sendable {
        public let pid: pid_t
        public let group: pid_t
    }

    /// Why cowork is stopping this worker, as told to it by whoever won the
    /// ending. The guardian never decides this; it carries out what the claim
    /// already committed (ADR 018 clauses 4 and 5).
    public enum Cause: Equatable, Sendable {
        case cancelled, timedOut, shutdown
    }

    /// Everything a live session needs at the spawn, and nothing about what it
    /// will become.
    ///
    /// It is handed in rather than derived here, because the driver is FROZEN
    /// into the dispatch before the worker exists: a guardian that looked one
    /// up would look it up in whatever configuration this process happens to
    /// hold, which is the thing the freeze exists to stop mattering.
    public struct Conversation: Sendable {
        public let driver: SessionDriver
        public let bounds: SessionBounds
        /// Where the worker appends its per-turn results — `COWORK_TURN_PATH`.
        public let journal: URL
        /// The dispatch's own `COWORK_DECLARE_TOKEN`. A result sealed with any
        /// other secret is not this dispatch's.
        public let token: String
        /// The initial task. It is turn 1 explicitly, and it is delivered as a
        /// frame exactly like every later turn — the driver owns delivery, so
        /// there is no second shape for the first message.
        public let firstTurn: String

        public init(driver: SessionDriver, bounds: SessionBounds, journal: URL,
                    token: String, firstTurn: String) {
            self.driver = driver
            self.bounds = bounds
            self.journal = journal
            self.token = token
            self.firstTurn = firstTurn
        }
    }

    /// The guardian was asked for something its phase cannot give.
    public enum Refusal: Error, Equatable, Sendable {
        /// An ending won before the spawn, so no spawn was made. Refused by
        /// name rather than returning quietly: a caller that read this as a
        /// successful launch would go on to wait for a worker that does not
        /// exist.
        case launchPrevented(Cause)
        /// Started twice. The second spawn would be a worker nobody is holding
        /// the identity of, which is a process cowork can neither stop nor reap.
        case alreadyStarted
    }

    /// Where this worker is in its one life.
    ///
    /// The order is the whole point. `reaped` is absorbing, and nothing leaves
    /// it: after it, the identifier is not cowork's to signal, ask about, or
    /// reap again.
    enum Phase {
        case notSpawned
        /// A claim won before the spawn. For a backend that carries its task in
        /// argv, spawning IS disclosure, so nothing later can take it back —
        /// which is why this state refuses the launch outright rather than
        /// starting the worker and killing it (ADR 018 clause 8).
        case preventedBefore(Cause)
        case live(Identity)
        /// It has ended and has NOT been reaped. The zombie is what keeps the
        /// group identifier reserved, so this is the state in which a group can
        /// still be safely signalled.
        case exitObserved(Identity, ExitStatus)
        /// Somebody is already carrying out an ending. Claimed before the first
        /// signal, so a second caller arriving mid-grace defers instead of
        /// signalling the same group again.
        case terminating(Identity, Cause)
        /// The group has been killed and the survey is running, between the
        /// kill and the reap — the un-reaped leader still reserves the group
        /// id, so this is the one window a fresh scan can trust. Entered
        /// SYNCHRONOUSLY with the group kill, because the survey is a
        /// suspension inside `conclude` and the actor is re-entrant there: a
        /// caller arriving mid-survey must find a phase that says "an ending
        /// is being carried out", not walk toward a second reap or a
        /// provisional `unchecked`.
        case verifying(Identity)
        case reaped(FinalStatus)
    }

    private let invocation: Invocation
    /// The grant this worker is started in, BORROWED for the length of the
    /// spawn. Its open directory belongs to whoever resolved it and is closed
    /// there; a guardian that closed it would take the handle away from a
    /// dispatch that had not finished failing yet.
    private let workspace: ResolvedWorkspace?
    private let bound: ExecutionBound
    private let mark: DispatchID?
    private let root: String?
    private let channel: DeclarationChannel?
    private let control: any ProcessControl
    private let events: any ProcessEventSource
    /// The eyes of the survey this guardian runs at conclude (ADR 022 clause
    /// 7), injected like `control` and for the same reason. `nil` is a
    /// guardian with no discovery, whose endings stay `unchecked` — the
    /// truthful answer for a search that cannot run.
    ///
    /// `start()` records the spawn ledger through it, and `conclude` runs a
    /// `ContainmentVerifier` between the group kill and the reap, from the
    /// explicit `verifying` phase entered synchronously before any await.
    private let discovery: (any ProcessDiscovery)?

    /// Every (pid, start_time) recorded at spawn — the ledger of ADR 022
    /// clause 7. No periodic descendant observer in v1: the spike proved a
    /// helper can `setsid` within microseconds of birth, faster than any poll,
    /// so the exec-time mark scan is the backstop and this holds what the
    /// spawn itself could witness.
    private var ledger: [SpawnLedgerEntry] = []
    /// The conversation this worker is holding, or `nil` for a one-shot.
    ///
    /// It decides the one thing the spike found cannot be generalised: stdin
    /// lifetime. A one-shot worker's EOF is part of its contract — a worker
    /// that slurps its task cannot start without it — and an interactive one's
    /// pipe is how the next turn arrives.
    ///
    /// `nonisolated` because it is decided before the worker exists and never
    /// changes: a registry deciding whether to supervise a conversation is
    /// asking about the guardian's SHAPE, not about its phase, and making that
    /// question suspend would serialise it behind whatever the worker is doing.
    public nonisolated let conversation: Conversation?

    /// Which reviewed verdict rule decides this worker's ending.
    ///
    /// Frozen on the guardian rather than re-read from configuration at
    /// settlement: the rule that admitted the launch is the rule that judges
    /// it, and a configuration reload mid-run cannot change what a live
    /// worker is owed. `nonisolated` for the same reason `conversation` is —
    /// the registry decides a verdict from the guardian's SHAPE, not its phase.
    public nonisolated let verdictRule: Descriptor.VerdictRule
    /// How this worker's answer is read out of what it printed.
    ///
    /// Beside `verdictRule` and for the same reason: settlement must surface
    /// the configured answer (a stream-json `result` field, raw bytes, …)
    /// without consulting a configuration that may have moved.
    public nonisolated let outputKind: Descriptor.Output
    /// WHERE this worker's continuation handle is read from, or `nil` for a row
    /// that declares no continuation mechanism.
    ///
    /// Frozen here beside the verdict rule and the answer shape, and for their
    /// reason: the row that admitted this launch is the row whose field the
    /// capture reads, and a configuration told to read the handle from
    /// somewhere else after the run must not change what THIS worker's stdout
    /// was scanned for.
    private nonisolated let continuationField: String?

    /// Where this worker's four files are, or `nil` for an ordinary attached
    /// run holding pipes.
    ///
    /// **One field decides the whole difference**, and it decides it in exactly
    /// three places: which spawn verb `start` calls, whether any pipe, ring,
    /// stream source or stdin writer is built at all, and where `conclude` takes
    /// the transcript from. Everything else in this actor — the phase machine,
    /// the ceiling, `terminate`, the survey, the reap — is untouched, because
    /// none of it depends on how the bytes arrived.
    ///
    /// `nonisolated` because it is decided before the worker exists and never
    /// changes, exactly as `conversation` and `verdictRule` are.
    private nonisolated let detached: DetachedSinks?

    private var phase: Phase = .notSpawned

    /// The writer holding this session's stdin open. `nil` for a one-shot,
    /// whose stdin is written and closed on the way to the wait.
    private var input: SessionInput?

    /// Where the one-shot writer settles what became of the task hand-over.
    /// `nil` for a conversation, whose turns settle through `SessionInput`'s
    /// own settlements — the one-shot hand-over carried no bytes there, and
    /// the whole of nothing is delivered.
    private var taskHandOver: TaskHandOver?

    /// When this worker's total ceiling passes. Measured from the spawn and not
    /// from whenever somebody got round to waiting, because the bound is wall
    /// time the WORKER has had (ADR 019 clause 4) — anchoring it at the wait
    /// would hand a late caller a fresh hour.
    private var deadline: ContinuousClock.Instant?

    /// The same ceiling on the wall clock, for the record a later process reads.
    /// Set once, at the spawn, beside `deadline` — see `deadlineUnixSeconds`.
    private var wallDeadline: Int?

    /// The detached worker as the spawn witnessed it. Taken there and never
    /// re-read — see `recordedWorker`.
    private var recorded: RecordedWorker?

    /// Whether this guardian took over a worker it did not start.
    ///
    /// It changes exactly two things and nothing else: the ending is read off
    /// the disk rather than reaped, and the liveness is polled rather than
    /// noticed. Both because the worker is not this process's child — see
    /// `adopt`.
    private var adopted = false

    /// The worker's three handles, held for the whole run.
    ///
    /// Held rather than dropped: releasing a `Pipe` closes the read ends, and
    /// the worker's next write to a closed pipe kills it. They are closed at the
    /// reap, where the run is genuinely over.
    private var stdio: (input: Pipe, output: Pipe, errors: Pipe)?

    /// What the worker has said on each of its two channels so far.
    ///
    /// Kept apart rather than merged, because ADR 020 clause 2 says a CLI's
    /// channels are captured separately: interleaving them would hand the
    /// caller a transcript neither channel ever produced.
    ///
    /// RAW BYTES, in a buffer allocated before the worker started. A
    /// `Transcript` holds a `String`, so a byte that is not valid UTF-8 would
    /// be replaced on the way in and the original gone irreversibly — the
    /// right shape for a text summary and the wrong one for a store.
    private var streams: (output: CaptureRing, errors: CaptureRing)?
    private var mirror: LiveMirror?
    private let liveDirectory: URL?
    private let mirrorBytes: Int
    /// Both channels, frozen, once the run is over. Taken in the same turn the
    /// rings are given up, so the sealer reads a value rather than reaching
    /// into live state.
    private var frozen: CapturedOutput?
    /// How big each ring is, admitted against the machine-wide commitment
    /// BEFORE this guardian was built. Zero means capture was not admitted,
    /// and the dispatch was told so rather than silently given less.
    private let ringBytes: Int
    /// What COWORK ITSELF RESOLVED for this dispatch and put in the worker's
    /// environment, so the rings can replace it on the way in (ADR 006 clause
    /// 7). Empty for a dispatch that declared no credential, and empty is the
    /// case that costs the capture path nothing at all.
    ///
    /// It travels with the LAUNCH rather than being read from configuration
    /// here, for the reason the verdict rule and the output kind do: this
    /// guardian judges the launch it was given, and a value re-resolved later
    /// could be a different value from the one the worker was handed.
    private let redacting: CredentialRedaction
    /// How long the reap waits for the task hand-over to settle before it
    /// answers `undetermined`.
    ///
    /// Named and injectable for the reason `TeardownRunner.deadline` is: the
    /// three-valued delivery exists so a reap racing the writer can say "the
    /// run is over and nobody can say" instead of guessing, and a bound only
    /// reachable by winning a real race is a branch nothing can pin. Every
    /// production caller takes the default.
    public static let handOverBound: Duration = .milliseconds(500)
    private let handOverBound: Duration

    /// Whether the total ceiling is still this guardian's to enforce.
    ///
    /// It stops being so the moment a registry takes this guardian on. A
    /// guardian that kept its own ceiling as well would kill on an ending
    /// nobody had claimed, and the exit its own signal produced would then be
    /// published as the worker's failure — cancellation's lie wearing the
    /// timeout's name (ADR 018 clause 8).
    private var ceilingIsOurs = true

    /// Whether the sources and handles have already been given up. Once,
    /// because closing a descriptor twice aborts the process and stopping a
    /// source twice waits on a gate nobody will open again.
    private var released = false

    /// Everyone suspended inside this guardian, by the ticket they were given.
    ///
    /// Keyed by ticket rather than held in a list because an expiry must remove
    /// exactly its own waiter. Removing by position would release whichever
    /// waiter happened to be first, so a caller waiting on the exit could be
    /// woken by somebody else's grace period.
    private var waiting: [Ticket: CheckedContinuation<Void, Never>] = [:]
    private var nextTicket: Ticket = 0

    /// One waiter's claim on its own continuation. A counter and not a UUID: it
    /// is read only inside this actor, and uniqueness within one process is the
    /// whole of what it has to promise.
    private typealias Ticket = UInt64

    public init(invocation: Invocation, workspace: ResolvedWorkspace?, bound: ExecutionBound,
                mark: DispatchID?, root: String? = nil, channel: DeclarationChannel?,
                control: any ProcessControl, events: any ProcessEventSource,
                discovery: (any ProcessDiscovery)? = nil,
                conversation: Conversation? = nil,
                verdictRule: Descriptor.VerdictRule = .exitCode,
                outputKind: Descriptor.Output = .raw,
                continuationField: String? = nil,
                ringBytes: Int = RetentionBudget.default.liveBytesPerSource,
                liveDirectory: URL? = nil, mirrorBytes: Int = 0,
                redacting: CredentialRedaction = .none,
                handOverBound: Duration = Guardian.handOverBound,
                detached: DetachedSinks? = nil) {
        self.detached = detached
        self.continuationField = continuationField
        self.handOverBound = handOverBound
        self.ringBytes = ringBytes
        self.redacting = redacting
        self.invocation = invocation
        self.workspace = workspace
        self.bound = bound
        self.mark = mark
        self.root = root
        self.channel = channel
        self.control = control
        self.events = events
        self.discovery = discovery
        self.verdictRule = verdictRule
        self.outputKind = outputKind
        self.conversation = conversation
        self.liveDirectory = liveDirectory
        self.mirrorBytes = mirrorBytes
    }

    /// The worker this guardian holds, or `nil` when it holds none.
    ///
    /// `nil` after the reap as well as before the spawn, and deliberately so.
    /// The number is free for reuse the instant the reap returns, so handing it
    /// out afterwards would invite exactly the use it must never have again.
    public var identity: Identity? {
        switch phase {
        case let .live(identity): identity
        case let .exitObserved(identity, _): identity
        case let .terminating(identity, _): identity
        // Still truthfully held: the survey runs before the reap, so the
        // number is reserved by the un-reaped leader for this whole phase.
        case let .verifying(identity): identity
        case .notSpawned, .preventedBefore, .reaped: nil
        }
    }

    /// What this run finally amounted to, or `nil` while it is not over.
    ///
    /// Read by whoever settles the record: the ending alone does not say what
    /// can be claimed about containment or whether the transcripts reached
    /// EOF, and those are facts a record carries in their own right rather
    /// than behind the verdict (ADR 018 clauses 10 and 17).
    public var completion: FinalStatus? {
        if case let .reaped(final) = phase { final } else { nil }
    }

    /// How long this worker has left before its total ceiling, or `nil` when
    /// there is no ceiling to run at all.
    ///
    /// THREE things return nil and they are all the same answer to the caller —
    /// there is nothing here to wait out. Nothing was started; the run is
    /// already over; or the row declared no `timeout_seconds`, which is now the
    /// ordinary case rather than an exotic one. A supervisor reads this to
    /// decide whether to wait at all, so nil must never be filled in with a
    /// number on the way past.
    ///
    /// Measured from the SPAWN rather than from the moment somebody asked, so
    /// a supervisor that arrives late inherits what is left of the worker's
    /// wall time instead of granting it a fresh ceiling (ADR 019 clause 4).
    public var untilCeiling: Duration? {
        switch phase {
        case .notSpawned, .preventedBefore, .reaped: nil
        case .live, .exitObserved, .terminating, .verifying: remainingTime()
        }
    }

    /// The total ceiling belongs to somebody else from here.
    ///
    /// Called by whoever takes responsibility for enforcing it. Two enforcers
    /// is the defect, not one too few: a guardian killing at its own ceiling
    /// signals before any ending has been claimed, and the exit that produces
    /// then reaches the record as an ordinary signalled failure — cowork
    /// publishing its own action as the worker's fault (ADR 018 clause 8).
    public func cedeCeiling() {
        ceilingIsOurs = false
    }

    /// Whether this worker has already ended, and how.
    ///
    /// Asked BEFORE an ending is claimed on its behalf. "Whichever finished
    /// first" answers which continuation the scheduler resumed, not which event
    /// happened — so a worker that finished a microsecond inside its ceiling,
    /// with only its exit notice running late, would be recorded as having
    /// overrun. That is cowork stating something untrue about work that was
    /// fine.
    ///
    /// A live worker found to have ended is written down as such, exactly as
    /// its own notice would have done. Learning an ending and then forgetting
    /// it would leave the next caller asking the kernel the same question again
    /// and acting on whichever answer it happened to get.
    public func endingIfAlreadyOver() -> ExitStatus? {
        switch phase {
        case .notSpawned, .preventedBefore:
            return nil
        case let .exitObserved(_, exit):
            return exit
        case let .reaped(final):
            return final.exit
        case .terminating, .verifying:
            // Somebody is already carrying an ending out. Answering here would
            // invite a second claimant into a race that has been decided.
            return nil
        case let .live(identity):
            guard let exit = ending(of: identity) else { return nil }
            phase = .exitObserved(identity, exit)
            wakeEveryone()
            return exit
        }
    }

    /// An ending won before the worker was started, so it must never be started.
    ///
    /// Only from `notSpawned`. Once a process exists, the way to end it is
    /// `terminate` — preventing a launch that already happened would leave a
    /// live worker with nobody holding it.
    public func preventLaunch(_ cause: Cause) async {
        guard case .notSpawned = phase else { return }
        phase = .preventedBefore(cause)
    }

    /// Start the worker, and hold it from here.
    ///
    /// Throws before touching `ProcessControl` when an ending already won. For a
    /// backend that carries its task in argv, the spawn IS the disclosure of
    /// that task, so there is no later kill that could take it back — the only
    /// containment is not making the call.
    public func start() async throws {
        switch phase {
        case let .preventedBefore(cause):
            throw Refusal.launchPrevented(cause)
        case .notSpawned:
            break
        case .live, .exitObserved, .terminating, .verifying, .reaped:
            throw Refusal.alreadyStarted
        }

        let environment = ChildEnvironment.built(declaring: invocation.environment,
                                                 marking: mark, rooted: root, offering: channel,
                                                 holdingAConversation: conversation != nil)
        if let detached {
            try startDetached(detached, environment: environment)
            return
        }

        let handles = (input: Pipe(), output: Pipe(), errors: Pipe())
        let pid = try control.spawn(invocation, in: workspace, environment: environment,
                                    stdio: handles)

        // The child owns its output ends now. A parent still holding a write
        // end is a pipe that never reaches EOF for us.
        //
        // The INPUT read end splits by worker shape, and both halves are
        // load-bearing. For a ONE-SHOT it is kept until the reap: EOF for the
        // worker is decided by the write ends alone, so holding it costs the
        // child nothing — and it makes the hand-over settlement a fact
        // instead of a race. With the read end held, a task that fits the
        // pipe is delivered whole however fast the worker exits, and EPIPE
        // can only mean what `fault` claims — bytes still undelivered when
        // the run was already over. Closed at spawn, a worker that beat the
        // writer to its own exit widowed the pipe and failed a four-byte
        // hand-over the buffer would have carried.
        //
        // For a CONVERSATION it is closed here, exactly as before: a session
        // worker that closes its own stdin is DECLARING the channel over, and
        // the EPIPE that only a widowed pipe can raise is how `SessionInput`
        // learns it — held open, a broken input channel would block for ever
        // instead of settling as the fault it is.
        try? handles.output.fileHandleForWriting.close()
        try? handles.errors.fileHandleForWriting.close()
        if conversation != nil {
            try? handles.input.fileHandleForReading.close()
        }
        stdio = handles
        // THE WORKER'S IDENTITY, taken the instant the pid exists, for an
        // attached run exactly as for a detached one. It was taken only for a
        // detached run until 2026-09-03, on the belief that an attached
        // worker's identity had a better home than a file. Three attached
        // workers then outlived a replaced cowork for an hour, and the sweep
        // built to stop such a worker found records naming nobody.
        if let discovery, let observed = discovery.identity(of: pid) {
            recorded = RecordedWorker(pid: pid, started: observed.started, group: pid)
        }

        let identity = Identity(pid: pid, group: pid)
        phase = .live(identity)
        // Only where the row asked for one. No total is no deadline — not a
        // distant one — so nothing here can ever produce a `timed_out` verdict
        // off a bound nobody chose.
        deadline = bound.total.map { .now + $0 }

        // The ledger entry, written the moment the pid exists (ADR 022 clause
        // 7). The start time travels with it because the pid alone is
        // worthless by the time anybody reads it back. A worker already gone
        // by this read simply leaves no entry — the mark and the group still
        // cover it, and a pair invented here would be the pid-reuse kill
        // waiting to happen.
        if let discovery, let observed = discovery.identity(of: pid) {
            ledger.append(SpawnLedgerEntry(pid: pid, started: observed.started))
        }

        // The readers are armed BEFORE the task is handed over. A worker that
        // fills its output pipe before it reads its own stdin would otherwise
        // wedge both ends at once: the child blocked writing, cowork blocked
        // writing.
        // Both channels, and it is one parameter rather than two behaviours: a
        // worker can echo its environment to either, and a build that redacted
        // one branch of this expression would look correct in every test that
        // used the other.
        // STDOUT ONLY carries the continuation field. A handle is something a
        // worker publishes in its answer, and scanning stderr as well would let
        // a progress line on the wrong channel decide what a run issued.
        let collected = (output: CaptureRing(capacity: ringBytes,
                                             scanningFor: continuationField,
                                             redacting: redacting),
                         errors: CaptureRing(capacity: ringBytes, redacting: redacting))
        streams = collected
        if let liveDirectory {
            mirror = LiveMirror(directory: liveDirectory, bound: mirrorBytes,
                                output: collected.output, errors: collected.errors)
            mirror?.start()
        }
        // Bytes arrive on the source's own thread, outside this actor. They go
        // straight into the ring rather than back through a `Task` or a queue,
        // and both halves of that matter. A hop per read would reorder two
        // deliveries the source made in order. An ENQUEUE that returned
        // immediately would look identical and still retain every pending
        // `Data`, so memory would grow without bound in front of the bound —
        // "never block" is necessary and not sufficient (round 5, finding 4).
        events.onStream(descriptor: handles.output.fileHandleForReading.fileDescriptor) {
            Self.deliver($0, to: collected.output)
        }
        events.onStream(descriptor: handles.errors.fileHandleForReading.fileDescriptor) {
            Self.deliver($0, to: collected.errors)
        }
        // Stdin lifetime is the DRIVER's, and the spike is why it cannot be
        // generalised either way. A one-shot worker that slurps its task waits
        // for ever on a pipe held open for it; a turn-taking worker that sees
        // EOF after the first write leaves, and turns two and three are written
        // to nothing.
        if let conversation {
            let writer = SessionInput(writing: handles.input.fileHandleForWriting)
            input = writer
            writer.deliver(SessionProtocol.frame(turn: 1, message: conversation.firstTurn),
                           asTurn: 1)
        } else {
            let slot = TaskHandOver()
            taskHandOver = slot
            Self.deliver(invocation.stdin, to: handles.input.fileHandleForWriting,
                         settling: slot)
        }

        // The handler does one thing: hand the notice to this actor. It runs on
        // whatever thread the source delivers on — OUTSIDE the actor — so a
        // syscall made here would be a wait or a signal happening beside the
        // phase machine rather than under it, which is the one thing that could
        // produce a second reap. Everything real happens after re-entering.
        //
        // Weakly, because registration outlives the guardian's usefulness: a
        // strong capture would keep a finished guardian alive inside a handler
        // nobody is going to call.
        events.onExit(of: pid) { [weak self] in
            Task { await self?.noticeExit() }
        }
    }

    /// Start a worker that must outlive this process, and hold it while this
    /// process is here to.
    ///
    /// **Everything the attached path builds is deliberately absent.** No pipes,
    /// so nothing of this process's reaches the worker and its parent's death
    /// cannot raise `SIGPIPE` in it; no rings, no stream sources and no live
    /// mirror, because the files under the records store ARE the transcript and
    /// a second copy of them in memory would be a second answer that can
    /// disagree; no stdin writer, because the task was written to a file before
    /// the spawn and the worker reads it at its own pace.
    ///
    /// Everything else is the same run. The exit notice, the ledger entry, the
    /// deadline and the phase are all built exactly as an attached worker's are,
    /// because a detached worker IS still this process's child — `setsid` moves
    /// the session, not the parentage — and while this process lives it is held
    /// in the ordinary way.
    private func startDetached(_ sinks: DetachedSinks,
                               environment: [String: String]) throws {
        // The task first, and BEFORE the spawn: the worker opens this file as
        // its own stdin as it starts, so a file written afterwards would be a
        // brief the worker had already read past.
        if let input = sinks.input {
            do {
                try FileManager.default.createDirectory(
                    at: input.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                try (invocation.stdin ?? Data()).write(to: input, options: .atomic)
            } catch {
                // A worker cannot be started on a brief that was not delivered.
                // Spawning anyway would run it on an empty stdin and report
                // whatever it did as this task's answer.
                throw SpawnFailure.couldNotContain("writing the detached task file",
                                                   errno: EIO)
            }
        }

        let pid = try control.spawnDetached(invocation, in: workspace,
                                            environment: environment, sinks: sinks)
        // The pid IS the group, because the worker is a session leader — so
        // `terminate`, the survey and every cancel path signal exactly what they
        // signal for an attached worker.
        let identity = Identity(pid: pid, group: pid)
        phase = .live(identity)
        deadline = bound.total.map { .now + $0 }
        wallDeadline = bound.total.map {
            Int(Date().timeIntervalSince1970) + Int($0.components.seconds)
        }

        // The ledger entry and the durable worker are ONE read, taken here, the
        // instant the pid exists. Asking again later would be a race the record
        // loses: a fast worker is a zombie within milliseconds, `identity(of:)`
        // reports a corpse as gone, and the record would name no worker at all —
        // so the next cowork would find a detached record with nothing to adopt
        // and leave it `running` for ever, with its transcript sitting on the
        // disk beside it.
        if let discovery, let observed = discovery.identity(of: pid) {
            ledger.append(SpawnLedgerEntry(pid: pid, started: observed.started))
            recorded = RecordedWorker(pid: pid, started: observed.started, group: pid)
        }

        events.onExit(of: pid) { [weak self] in
            Task { await self?.noticeExit() }
        }
    }

    /// Take over a detached worker this process did NOT start.
    ///
    /// **The whole difference from `start()` is that there is no spawn and no
    /// child.** The worker belongs to a cowork that is gone, so:
    ///
    /// ```
    ///   liveness      polled through `identity(of:)`, because there is no exit
    ///                 notice to subscribe to for a process that is not ours —
    ///                 and the START TIME is re-checked on EVERY poll, so the
    ///                 reuse guard runs continuously rather than once
    ///   the ending    read off the file the worker's own wrapper wrote, because
    ///                 `wait(2)` refuses a process that is not this process's
    ///                 child and there is no status left in the kernel to take
    ///   the ceiling   the absolute second off the record, so a bound set by a
    ///                 process that has died is still the bound
    /// ```
    ///
    /// Everything after that is the ordinary run: the phase machine, `terminate`,
    /// the survey, the transcript off the files, and the same settlement path
    /// every other dispatch takes. That is the point of doing it here rather
    /// than in a second component — an adopted run must not be a second kind of
    /// run with a second answer for what a verdict means.
    ///
    /// Refuses if this guardian has already been started or adopted, on the same
    /// rule `start()` keeps.
    public func adopt(_ worker: RecordedWorker, deadline: Int?) async throws {
        switch phase {
        case let .preventedBefore(cause): throw Refusal.launchPrevented(cause)
        case .notSpawned: break
        case .live, .exitObserved, .terminating, .verifying, .reaped:
            throw Refusal.alreadyStarted
        }
        recorded = worker
        wallDeadline = deadline
        ledger.append(SpawnLedgerEntry(pid: worker.pid, started: worker.started))
        phase = .live(Identity(pid: worker.pid, group: worker.group))
        // No `ContinuousClock` deadline at all, even where the record names one.
        // The bound this run is under was measured from a spawn in another
        // process, and anchoring a fresh instant here would grant the worker a
        // whole new ceiling — the exact defect measuring from the spawn exists
        // to prevent. Whether it has already passed is asked of the WALL CLOCK,
        // once, by the observer that adopted it.
        adopted = true
    }

    /// Whether the worker this guardian holds is still the one that was
    /// recorded, asked of the kernel right now.
    ///
    /// **The reused-pid guard, and it runs on every ask rather than once.** A
    /// pid whose start time no longer matches is not this dispatch's worker: the
    /// number was freed and reissued while nobody was watching, and everything
    /// that follows — waiting on it, signalling it, calling its output this
    /// dispatch's — would be about a stranger.
    ///
    /// `false` also for a worker that is simply gone, which is the ordinary way
    /// an adopted run ends. The two are told apart by the caller, because they
    /// mean different things: one is a finished run to settle, and the other is
    /// a record whose worker cannot be found at all.
    public func adoptedWorkerIsStillThere() -> Bool {
        guard adopted, let recorded, let discovery,
              let identity = discovery.identity(of: recorded.pid) else { return false }
        return recorded.isStill(identity)
    }

    /// Whether this adopted run's ceiling passed before anybody was watching.
    ///
    /// Asked of the WALL CLOCK, because the bound was set by a process that has
    /// since died and a monotonic instant does not cross that boundary. A run
    /// whose row declared no ceiling is never past one.
    public func adoptedRunIsPastItsBound(at now: Int = Int(Date().timeIntervalSince1970))
        -> Bool {
        guard adopted, let recorded else { return false }
        return recorded.isPast(deadline: wallDeadline, at: now)
    }

    /// The worker this guardian started, as a later process would have to find
    /// it — or `nil` when this run has no such worker to record.
    ///
    /// Recorded for EVERY run, attached or detached. It was `nil` for an
    /// attached run until 2026-09-03, on the belief that an attached worker
    /// dies with the process holding it, so a file was the wrong place for its
    /// identity. The belief is only true of a worker that writes: a quiet one
    /// survives its parent, and three did — running under launchd for an hour
    /// with records that said `cancelled`, and no cowork able to find them
    /// because no record named them. `nil` only for a worker already gone
    /// before its start time could be read at the spawn, because half a pair is
    /// not an identity and a pid recorded alone is the reuse kill waiting to
    /// happen.
    public var recordedWorker: RecordedWorker? { recorded }

    /// The absolute second this run's ceiling passes, or `nil` for a run with
    /// none — the wall-clock spelling of `deadline`, for a record another
    /// process has to read.
    ///
    /// **Taken at the SPAWN and remembered**, never computed when somebody asks.
    /// The bound is wall time the WORKER has had (ADR 019 clause 4), so a
    /// deadline derived at the moment of the question would hand a late reader a
    /// fresh ceiling — the exact defect anchoring `deadline` at the spawn
    /// exists to prevent, arriving through the durable door.
    public var deadlineUnixSeconds: Int? { wallDeadline }

    /// Stop this worker on somebody else's decision, and say what can be claimed
    /// about containment afterwards.
    ///
    /// Asked, then made (ADR 022 clause 6): SIGTERM, a bounded grace, then
    /// SIGKILL regardless — a worker that traps the asking and ignores it must
    /// not become unkillable by doing so.
    public func terminate(_ cause: Cause) async -> Containment {
        switch phase {
        case .notSpawned:
            // Nothing has been started, so ending it means making sure nothing
            // ever is. Signalling here would be aimed at no process at all.
            phase = .preventedBefore(cause)
            return .unchecked
        case .preventedBefore:
            return .unchecked
        case let .reaped(final):
            // A LATE request, and the reason nothing happens here. The
            // identifier was freed by the reap, so a kill on this path would be
            // aimed at whichever process was given it next. The recorded answer
            // is the only honest one.
            return final.containment
        case let .exitObserved(identity, _):
            // Already ended. It is offered no courtesy signal — there is nobody
            // left to be courteous to — but the GROUP still goes, because a
            // helper the worker started can outlive it.
            let final = await conclude(identity, reachedDeadline: false)
            return final.containment
        case .terminating, .verifying:
            // Somebody is already carrying out an ending. A second SIGTERM
            // would buy nothing and a second reap would be the defect this
            // whole type exists to prevent, so this waits for theirs — and a
            // survey mid-flight is waited out too, so the answer is the
            // verdict the ending settled, never a provisional `unchecked`.
            return await awaitingSomebodyElsesEnding()
        case let .live(identity):
            // The cause is what says whether this run overran, because the
            // ceiling is no longer this guardian's to notice: a registry that
            // claimed `timed_out` and then commanded the stop is the only thing
            // that knows, and a report saying otherwise would name the wrong
            // reason for a worker cowork killed.
            let final = await stop(identity, cause,
                                   becauseDeadlinePassed: cause == .timedOut)
            return final.containment
        }
    }

    /// Wait for this worker to be finished with, and report what it produced.
    ///
    /// It owns the ceiling only while nobody has taken it — see `cedeCeiling`.
    /// A ceded ceiling makes this an unbounded wait on purpose: the supervisor
    /// that holds it will claim the ending and then command the stop, and this
    /// wakes on the phase that leaves behind.
    public func settled() async -> CompletedRun {
        while true {
            switch phase {
            case .notSpawned, .preventedBefore:
                // No child ever existed, so there is nothing to report about
                // one. The ending itself belongs to whoever claimed it.
                return Self.nothingRan
            case let .reaped(final):
                return report(final)
            case let .exitObserved(identity, _):
                // Concluded here. There is no suspension between reading this
                // phase and the transition into `verifying` at the top of
                // `conclude` — a same-actor call suspends only where the body
                // does — which is what stops a second caller reading the same
                // phase and reaping as well.
                let final = await conclude(identity, reachedDeadline: false)
                return report(final)
            case .terminating, .verifying:
                await waitForChange(orAfter: nil)
                // RE-CHECKED, never assumed. The wait above is a suspension
                // point, and the phase this loop reads next is whatever the
                // ending that woke it left behind.
                continue
            case let .live(identity):
                guard ceilingIsOurs, let deadline, ContinuousClock.now >= deadline else {
                    // No limit once the ceiling is somebody else's. Waking on a
                    // deadline this guardian no longer enforces would spin
                    // against a clock that has already run out, taking the
                    // thread this actor runs on with it.
                    await waitForChange(orAfter: ceilingIsOurs ? remainingTime() : nil)
                    // RE-CHECKED for the same reason: an exit notice, a
                    // cancellation, or the ceiling may have run while this was
                    // suspended, and the phase decides which.
                    continue
                }
                // The ceiling passed and it is still ours. `stop` asks the child
                // before it claims anything — see the note there about which
                // fact "first result wins" actually answers.
                let final = await stop(identity, .timedOut, becauseDeadlinePassed: true)
                return report(final)
            }
        }
    }

    // MARK: The conversation

    /// Hand this worker the next turn, and answer immediately.
    ///
    /// **The write does not happen here and must not.** A pipe holds 64 KiB; a
    /// reply larger than that cannot fit, and a worker that stopped reading
    /// leaves it blocked in the kernel — so a writer sitting on this actor
    /// would hold every other question anybody asks this guardian, and a writer
    /// on the station's ordering point would stop `cancel` from ever being
    /// admitted. What settles the transfer arrives later, through
    /// `transferSettlements()`, because there is no second response to a reply
    /// that has already returned.
    public func deliver(turn: Int, message: String) {
        input?.deliver(SessionProtocol.frame(turn: turn, message: message), asTurn: turn)
    }

    /// The conversation is over: close the worker's stdin.
    ///
    /// **Closing stdin IS how an interactive worker is told the conversation is
    /// over** (the spike's finding B), which is what makes `finish` a clean
    /// ending rather than a kill. Queued behind whatever is still being
    /// written, so a close cannot overtake the last turn.
    public func endConversation() {
        input?.close()
    }

    /// What became of each turn's bytes since this was last asked.
    ///
    /// Taken rather than read, because a settlement is acted on exactly once —
    /// a fault claims an ending, and claiming it twice would settle one record
    /// over evidence whose waiters have already gone.
    public func transferSettlements() -> [(turn: Int, settlement: InputTransfer)] {
        input?.takeSettlements() ?? []
    }

    /// What the worker has put in its declaration channel SO FAR, while it is
    /// still running.
    ///
    /// The one-shot path deliberately reads this only at the reap, because a
    /// read taken mid-run cannot tell a finished statement from one being
    /// replaced (ADR 026 clause 4). A session has no such luxury: a worker that
    /// declares `needs_input` and then waits never exits, so a reader that
    /// waited for the reap would wait for ever on a dispatch that is over.
    ///
    /// The cost is paid rather than hidden. A statement caught half-written
    /// comes back `refused`, and a caller acts only on `declared` — so an
    /// incomplete write is looked at again on the next pass instead of being
    /// believed.
    public func declarationSoFar() -> DeclarationChannel.Read {
        guard conversation != nil else { return .none }
        return channel?.read() ?? .none
    }

    /// Every turn result the worker has declared so far.
    ///
    /// Read from the journal each time rather than remembered, so a result that
    /// arrived while nobody was looking is not lost. The seal is checked, and
    /// what it is worth is worth stating exactly: it tells this dispatch's
    /// results from a leftover journal or a worker that wrote to the wrong
    /// path. It is NOT a defence against a hostile sibling — every worker here
    /// runs as the same user, so a token in a file is a bearer token any of
    /// them can read — and that is acceptable only because such an attacker
    /// already owns the record store outright.
    public func turnResults() -> [SessionProtocol.TurnResult] {
        guard let conversation else { return [] }
        return SessionProtocol.results(inJournalAt: conversation.journal,
                                       sealedWith: conversation.token)
    }

    // MARK: -

    /// Ask this worker to stop, give it the grace it is owed, then make it.
    ///
    /// `becauseDeadlinePassed` says only why this was CALLED. Whether the run is
    /// reported as having overrun is decided below, by looking at the child.
    private func stop(_ identity: Identity, _ cause: Cause,
                      becauseDeadlinePassed: Bool) async -> FinalStatus {
        // Claimed BEFORE the first signal. Everything that arrives from here
        // reads `terminating` and defers, so there is exactly one path through
        // the sequence below.
        phase = .terminating(identity, cause)

        // The child is asked about before anything is claimed about it. "First
        // result wins" answers which CONTINUATION the scheduler resumed, not
        // which EVENT happened — so a worker that finished a microsecond inside
        // its ceiling, with only the notice running late, would be reported as
        // timed out. That is cowork stating something untrue about work that was
        // fine.
        if ending(of: identity) != nil {
            return await conclude(identity, reachedDeadline: false)
        }

        // Asked, then made. SIGKILL cannot be handled by anything, so going
        // straight to it denies a worker the chance to flush a partial answer or
        // stop the children it started, and the evidence the report carries is
        // worse for it.
        _ = control.signalGroup(identity.group, SIGTERM)
        await waitForChange(orAfter: bound.grace)

        // RE-CHECKED after the suspension, which is the whole reason this type
        // is a phase machine and not an actor. The grace period is exactly where
        // an exit notice lands and where another caller can run: if either of
        // them concluded the run, the reap has already happened and a second one
        // here would be aimed at a number that is no longer cowork's.
        if case let .reaped(final) = phase { return final }

        // The grace is over either way. A worker still here is made to go.
        return await conclude(identity, reachedDeadline: becauseDeadlinePassed)
    }

    /// One typed event, put where it belongs.
    ///
    /// `static` and doing nothing but an append or a `finish`: it runs on the
    /// source's own queue, which is also the queue this source's cancellation
    /// runs on, so anything slow here would starve the other descriptor and
    /// eventually the worker.
    private static func deliver(_ event: StreamEvent, to ring: CaptureRing) {
        switch event {
        case let .bytes(data): ring.append(data)
        case .eof: ring.finish(.eof)
        case let .failed(number): ring.finish(.readFault(errno: number))
        case .cutoff: ring.finish(.forcedCutoff)
        }
    }

    /// Hand this worker its task, and stop caring what it does with it — but
    /// not what BECAME of it, which settles into the slot.
    ///
    /// On its own thread, because the hand-over BLOCKS once the task is bigger
    /// than a pipe will hold — and every real brief is. Written on the way to
    /// the wait instead, a worker that never reads its own stdin would hold the
    /// spawn before the ceiling had begun to apply: the one shape the ceiling
    /// most exists for.
    ///
    /// Measured, not reasoned about: writing to a worker that exited without
    /// reading raised SIGPIPE and took the whole process down. Cowork dying
    /// because a worker ignored its stdin is not a containment defect, it is
    /// cowork losing every other dispatch it was holding.
    private static func deliver(_ task: Data?, to handle: FileHandle,
                                settling slot: TaskHandOver) {
        let descriptor = handle.fileDescriptor
        // Best effort, and it stays that way. A descriptor that will not take
        // the flag still gets the EPIPE check below; failing the spawn over it
        // would refuse a run for something the write already handles.
        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
        let writer = Thread {
            // Settled on EVERY path out, including the one with nothing to
            // write — the whole of nothing is delivered. The fact used to
            // exist for a microsecond on this thread and then be discarded;
            // the slot is where the reap comes to collect it.
            var outcome = FinalStatus.Delivery.complete
            if var remaining = task, !remaining.isEmpty {
                while !remaining.isEmpty {
                    let written = remaining.withUnsafeBytes {
                        Darwin.write(descriptor, $0.baseAddress, $0.count)
                    }
                    if written < 0 {
                        if errno == EINTR { continue }
                        // EPIPE. The guardian holds the read end for the
                        // whole run, so this can only arrive after the run is
                        // over — it means these bytes were still undelivered
                        // when the worker's life ended, which is precisely
                        // the fact `fault` states. Not a fault of cowork's;
                        // a brief the worker demonstrably never held is a
                        // fact the verdict is owed.
                        outcome = .fault
                        break
                    }
                    if written == 0 {
                        // A write that moves nothing moves nothing for ever.
                        outcome = .fault
                        break
                    }
                    remaining.removeFirst(written)
                }
            }
            // Closed through the handle that owns it, never with a bare
            // `close`: the handle closes it again when it goes, and closing a
            // descriptor twice aborts the process — the same failure this
            // thread exists to prevent, arriving by another door.
            //
            // Closed on every path. A worker that reads its own stdin must
            // reach EOF rather than wait for a write that is not coming. The
            // settle comes AFTER the close, because `complete` promises the
            // handle was closed too.
            try? handle.close()
            slot.settle(outcome)
        }
        writer.start()
    }

    /// Kill the group, survey, take the ending, and free the identifier. **The
    /// only path that reaps.**
    ///
    /// The group kill and the transition into `verifying` happen in ONE turn
    /// with no suspension between them, so no caller can slip into the gap the
    /// old synchronous conclude never had — everything arriving from here
    /// reads `verifying` and defers. The survey then runs between the kill and
    /// the reap, which is the only safe window: before the SIGKILL the
    /// survivors are still being made, and after the reap the group id is free
    /// for a stranger to wear. The transition into `reaped` is again one turn,
    /// so every other path finds the run already over.
    private func conclude(_ identity: Identity, reachedDeadline: Bool) async -> FinalStatus {
        // Everything the worker started goes now, while the un-reaped leader
        // still reserves the number being signalled. A grandchild outliving its
        // parent shell is the ordinary shape of an agent CLI, which is why the
        // GROUP is what goes rather than the child.
        _ = control.signalGroup(identity.group, SIGKILL)
        phase = .verifying(identity)

        // The survey, or the honest absence of one. `unchecked` survives only
        // where no discovery was given — a search that cannot run — and is
        // never the answer for a search that ran and failed, which is `fault`.
        var containment = Containment.unchecked
        if let discovery {
            let verifier = ContainmentVerifier(
                discovery: discovery,
                // A guardian with no mark still surveys by ledger and group; a
                // minted id matches no process, so the mark mechanism is
                // simply inert rather than wrongly permissive.
                dispatch: mark ?? DispatchID(),
                group: identity.group, ledger: ledger)
            containment = await verifier.survey()
        }

        // AN ADOPTED RUN IS NEVER REAPED, because it is not this process's
        // child: `wait(2)` answers ECHILD, and there is no status left in the
        // kernel to take. What the worker's own wrapper wrote down is the whole
        // of what anybody can know about how it ended.
        //
        // A run whose wrapper never got to write — one cowork itself SIGKILLed,
        // most plainly — comes back `unreported`, which is the case that
        // already exists for an ending nobody could describe and whose code is
        // negative so it can never be read as a success. Absent evidence is not
        // filled in (ADR 001 clause 7).
        var exit = ExitStatus.unreported
        if adopted {
            exit = detached.flatMap { DetachedEnding.read(from: $0.exit) }?.status ?? .unreported
            // Nothing else happens here. The survey above already ran, the
            // transcript below is taken off the files, and every remaining line
            // of this method is the same for an adopted run as for any other.
        } else {
            do {
                exit = ExitStatus(waitStatus: try control.reap(identity.pid))
            } catch {
                // A reap that failed means cowork cannot say the leader is
                // gone. Whatever the survey earned, reporting it would vouch
                // for containment nobody established — the fault outranks it.
                containment = .fault
            }
        }

        // The hand-over, collected AFTER the reap on purpose. The read end
        // this guardian held for the whole run is released now that the run
        // is over — the child is gone, so a writer still blocked in the
        // kernel takes EPIPE from this close and settles promptly, and what
        // it settles is exactly the fact being collected: bytes that were
        // still undelivered when the worker's life ended. The wait is
        // bounded, and the phase is still `verifying` across it, so
        // latecomers keep deferring; only a writer that genuinely cannot
        // answer inside the bound is `undetermined`, which is the whole
        // reason the state is three-valued rather than guessed at.
        try? stdio?.input.fileHandleForReading.close()
        let delivered = await settledHandOver()

        // Read here, and only here. The worker has gone, so a statement it
        // wrote mid-run and then withdrew cannot be caught half-written — a
        // read taken while it was still going would have no way to tell a
        // finished statement from one being replaced (ADR 026 clause 4).
        let declared: DeclarationChannel.Read = channel?.read() ?? .none

        // The cutoff, and then the backlog. The worker has gone, so everything
        // it ever wrote is readable now — leaving without taking it is the
        // difference between stopping a transcript and losing the end of one,
        // which is where a failure lives essentially by definition. The source
        // callbacks must quiesce before the snapshot is frozen; `verifying`
        // remains the phase across that wait, so another caller cannot settle
        // a partial capture while it is in flight.
        let sawEOF = harvest()
        await releaseStreams()
        // PARSED FOR EITHER REASON, because two different configured things
        // want it and each is enough on its own.
        //
        // `output = "stream_json_result"` names the reviewed extractor that
        // lifts the answer out of the frames; `verdict = "declared_result"`
        // judges the ending from the same parse. This used to ask only the
        // second question, so a row pairing the extractor with `verdict =
        // "exit_code"` loaded clean, reported nothing unimplemented, and
        // silently handed its caller raw protocol frames.
        //
        // WIDENED RATHER THAN MOVED, and that distinction is load-bearing.
        // Replacing this with `outputKind == .streamJSONResult` alone would
        // stop judging a `declared_result` row whose output is `raw` — and no
        // fixture in this suite would have caught it, because every other
        // `declared_result` row here also declares the extractor.
        //
        // Both read off the guardian, where they were frozen at launch beside
        // each other, so settlement asks the configuration that admitted this
        // worker rather than one that may have moved since.
        let streamResult = outputKind == .streamJSONResult || verdictRule == .declaredResult
            ? frozen.flatMap { StreamJSONResult.parsing($0.standardOutput.bytes) }
            : nil
        let final = FinalStatus(exit: exit, reachedDeadline: reachedDeadline,
                                containment: containment, sawEOF: sawEOF,
                                declaration: declared, streamResult: streamResult,
                                delivery: delivered)
        phase = .reaped(final)
        wakeEveryone()
        return final
    }

    /// What the one-shot writer settled, awaited briefly.
    ///
    /// A poll rather than a blocking wait, because this runs on the actor and
    /// a parked thread here parks every dispatch the executor serves. The
    /// nominal case answers on the first read — the writer settled long ago,
    /// or settles within microseconds of the reap freeing its blocked write.
    private func settledHandOver() async -> FinalStatus.Delivery {
        guard let slot = taskHandOver else { return .complete }
        let deadline = ContinuousClock.now + handOverBound
        while ContinuousClock.now < deadline {
            if let outcome = slot.outcome { return outcome }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return .undetermined
    }

    /// Take whatever each stream still holds, and say whether both were seen to
    /// end.
    ///
    /// Bounded, and that is the whole of the design. "Still readable" is not the
    /// same as "the dead worker's backlog": a grandchild that keeps writing
    /// keeps a pipe readable for ever, and an unbounded drain here would hold
    /// this actor — and every other dispatch it serves — against a stream
    /// nothing can stop it reading.
    private func harvest() -> SawEOF {
        // A detached run has no pipe to drain and nothing to be held open by a
        // grandchild: its channels are files, and a file holds every byte
        // anybody wrote to it whether or not the writer is still there.
        //
        // `yes` is EARNED here rather than assumed. The reap has already
        // happened by the time this runs, so the worker is gone — nothing more
        // can be appended by it — and what the files hold is the complete
        // channel rather than a tail cowork stopped listening to. That is
        // exactly what `sawEOF == .yes` claims, and it is the one claim a pipe
        // cut short can never make.
        if detached != nil { return .yes }
        guard let stdio, let streams else { return .unknown }
        // Both, never the first that answers. A stream left undrained loses the
        // end of what its channel said, and stderr is where a failing worker
        // usually said it.
        let output = Self.takeBacklog(from: stdio.output.fileHandleForReading,
                                      into: streams.output)
        let errors = Self.takeBacklog(from: stdio.errors.fileHandleForReading,
                                      into: streams.errors)
        return output == .yes && errors == .yes ? .yes : .no
    }

    /// Give the worker's output streams up properly, then everything else.
    ///
    /// Each source is cancelled and WAITED FOR before its descriptor is closed.
    /// Cancelling is a request rather than an answer — Dispatch runs the handler
    /// afterwards — so closing on the strength of the return would pull the
    /// descriptor out from under a handler still inside a read, which then reads
    /// whatever the kernel handed that number to next.
    private func releaseStreams() async {
        guard let stdio, !released else {
            relinquish()
            return
        }
        await events.stopReading(stdio.output.fileHandleForReading.fileDescriptor)
        await events.stopReading(stdio.errors.fileHandleForReading.fileDescriptor)
        relinquish()
    }

    /// Everything this run was holding, given up exactly once.
    ///
    /// Synchronous, so it can run from a `defer` on a path that failed before
    /// anything could be awaited. Exactly once, because closing a descriptor
    /// twice aborts the process.
    private func relinquish() {
        guard !released else { return }
        released = true
        // The session's writer goes first, and it is asked rather than told:
        // it may be blocked in a write to a worker that stopped reading, and
        // pulling the descriptor from under it would have it write to whatever
        // number the kernel handed out next. It abandons what it was carrying
        // and settles it as a fault, which is the truth — nobody delivered it.
        input?.abandon()
        input = nil
        // Registration outlives the thing it watches — a descriptor is closed
        // and its number handed to somebody else — so a source nobody stopped
        // is a handler running on a stranger's bytes.
        events.stop()
        mirror?.stop()
        try? stdio?.output.fileHandleForReading.close()
        try? stdio?.errors.fileHandleForReading.close()
        stdio = nil
        // Frozen after the handles have gone, so a delivery already in flight
        // cannot append to a transcript somebody has been handed. Freezing and
        // snapshotting are one turn, because they are one fact: a snapshot
        // taken either side of the freeze could miss a delivery or catch a ring
        // still being appended to.
        if let streams, frozen == nil {
            frozen = CapturedOutput(standardOutput: streams.output.freezeAndSnapshot(),
                                    standardError: streams.errors.freezeAndSnapshot())
        }
        // A detached run's bytes were never in a ring, so they are taken off the
        // disk here — at the same moment, and into the same value, so everything
        // downstream reads one shape. See `DetachedTranscript.frozen`.
        if let detached, frozen == nil {
            // Through the same redactor the ring would have run them through,
            // which is what makes a detached run's sealed generation
            // indistinguishable from an attached one's — and what lets a row
            // carrying a credential detach at all.
            frozen = DetachedTranscript.frozen(detached, keeping: ringBytes, redacting: redacting)
        }
    }

    /// The worker ended. Take the notice and nothing else.
    ///
    /// Runs on the actor, having been handed here by a handler that did no work
    /// of its own. It records the ending and does NOT reap: the reap belongs to
    /// whoever concludes the run, and a notice that reaped would be the second
    /// path through the one door this type keeps.
    private func noticeExit() {
        guard case let .live(identity) = phase else {
            // In `terminating` the ending is already somebody's and this only
            // shortens their grace; in `reaped` the number is not even cowork's
            // any more. Waking the waiters is all the notice is good for.
            wakeEveryone()
            return
        }
        // The NOTICE is what says it ended; the wait only says what it ended as.
        // A wait that cannot answer does not un-say the ending, so it is
        // recorded as an ending nobody could describe rather than dropped —
        // dropping it would leave a waiter suspended on a worker that has gone.
        phase = .exitObserved(identity, ending(of: identity) ?? .unreported)
        wakeEveryone()
    }

    /// How this worker ended, or `nil` while it is still running.
    ///
    /// WITHOUT reaping, because the zombie is what keeps the group identifier
    /// reserved — asking how a worker ended must never cost the number that
    /// answer is about.
    ///
    /// Never blocking. A blocking wait made from inside an actor parks the
    /// thread the actor runs on, and every other dispatch it serves waits behind
    /// a worker that may never finish.
    private func ending(of identity: Identity) -> ExitStatus? {
        do {
            guard let reported = try control.statusWithoutReaping(identity.pid,
                                                                  blocking: false) else {
                return nil
            }
            return ExitStatus(reported: reported)
        } catch {
            // The wait cannot answer — most plainly a child that is not cowork's
            // to wait for. Reading that as "still running" would spin to the
            // ceiling and report a timeout that never happened (ADR 001 clause
            // 8), so it counts as an ending that cannot be described. The reap
            // that follows fails too, and the containment says so.
            return .unreported
        }
    }

    /// Wait for somebody else's termination to finish, and answer with what it
    /// decided.
    private func awaitingSomebodyElsesEnding() async -> Containment {
        while true {
            // RE-CHECKED on every pass. This loop exists precisely because the
            // phase it is waiting on changes underneath it.
            switch phase {
            case let .reaped(final):
                return final.containment
            case .terminating, .verifying:
                // An ending is being carried out — including the survey, whose
                // verdict is still being earned. Waiting here is what stops a
                // latecomer reading a provisional `unchecked` off a run whose
                // real answer arrives a moment later.
                await waitForChange(orAfter: nil)
            case .notSpawned, .preventedBefore, .live, .exitObserved:
                // The termination gave the worker up without reaping it, which
                // nothing does today. Claiming containment cowork did not
                // establish would be worse than saying nothing.
                return .unchecked
            }
        }
    }

    /// How long this worker has left before its ceiling. Never negative: the
    /// caller checks the deadline first, and a negative sleep would be a wait
    /// that answers instantly for ever.
    private func remainingTime() -> Duration? {
        guard let deadline else { return nil }
        let now = ContinuousClock.now
        return now < deadline ? now.duration(to: deadline) : .zero
    }

    /// Suspend until the phase moves, or until `limit` runs out.
    ///
    /// Returning says only that something happened. What it was is read off the
    /// phase by the caller, because between the resume and the caller's next
    /// line the phase is whatever the resuming turn left it as.
    private func waitForChange(orAfter limit: Duration?) async {
        let ticket = nextTicket
        nextTicket += 1

        // Isolated to this actor rather than detached, so the expiry lands as an
        // ordinary turn behind whatever else is in flight. An expiry running
        // concurrently with an ending would be two claims on one waiter's
        // continuation, and resuming a continuation twice traps.
        var expiry: Task<Void, Never>?
        if let limit {
            expiry = Task { [self] in
                try? await Task.sleep(for: limit)
                wake(ticket)
            }
        }

        // The lost wakeup this closes: take a ticket, then register — and an
        // ending landing in between is never seen, so the caller waits out a
        // limit it did not need. The body of `withCheckedContinuation` runs on
        // this actor before the suspension takes effect, and the expiry above
        // cannot run until this actor yields, so nothing can resume a ticket
        // that is not yet in the table.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting[ticket] = continuation
        }
        expiry?.cancel()
    }

    /// Release one waiter. Removed before it is resumed, so no waiter can be
    /// resumed twice — once by the ending and once by an expiry still in flight
    /// — which traps in Swift rather than merely misbehaving.
    private func wake(_ ticket: Ticket) {
        waiting.removeValue(forKey: ticket)?.resume()
    }

    /// Release everyone, for the same reason and with the same care.
    private func wakeEveryone() {
        let pending = waiting
        waiting = [:]
        for continuation in pending.values { continuation.resume() }
    }

    /// What a finished worker produced.
    ///
    /// The transcripts are whatever the streams collected, kept tail-first by
    /// `Transcript`. A run with no streams reports empty, and empty is what
    /// cowork has rather than a claim that the worker said nothing.
    private func report(_ final: FinalStatus) -> CompletedRun {
        CompletedRun(exitStatus: final.exit.code,
                     standardOutput: Self.summarised(frozen?.standardOutput),
                     standardError: Self.summarised(frozen?.standardError),
                     terminatedBySignal: final.exit.wasSignalled,
                     reachedDeadline: final.reachedDeadline)
    }

    /// One channel as a DERIVED text view, or empty for a run that captured
    /// nothing. The rule itself lives on `CapturedSource`, because a second
    /// worker kind now reaches for it.
    private static func summarised(_ source: CapturedSource?) -> Transcript {
        source?.summarised ?? Transcript(text: "")
    }

    /// Both channels, frozen, or `nil` while this run is not over.
    ///
    /// What the sealer reads. A value rather than the rings themselves, so
    /// sealing cannot be a second reader of live state and cannot be reached
    /// before the descriptors are closed and the callbacks quiescent.
    public var captured: CapturedOutput? { frozen }

    /// What is reported for a run that never became a process.
    ///
    /// A negative status rather than zero. Zero is what a worker that ran and
    /// succeeded reports, and a launch that was prevented must never be readable
    /// as one — the ending that prevented it belongs to the record, and this
    /// says only that no child ever produced anything.
    private static let nothingRan = CompletedRun(
        exitStatus: ExitStatus.unreported.code,
        standardOutput: Transcript(text: ""),
        standardError: Transcript(text: ""))
}

//: @use-case:dispatch.lifecycle.a_task_the_worker_never_took_is_not_a_success
/// Where the one-shot writer's outcome waits for the reap to collect it.
///
/// A locked slot rather than a return value, because the two ends never meet
/// any other way: the write happens on its own thread — it BLOCKS for as long
/// as the worker declines to read — and the reap happens on the actor,
/// whenever the run ends. The same settlement discipline as `SessionInput`'s,
/// one value instead of a queue: the hand-over is one-shot, so the first
/// settle is the settlement.
private final class TaskHandOver: @unchecked Sendable {
    private let lock = NSLock()
    private var settled: FinalStatus.Delivery?

    /// What became of the hand-over, or `nil` while the writer has not said.
    var outcome: FinalStatus.Delivery? {
        lock.withLock { settled }
    }

    /// The writer's one answer. First settle wins, because there is exactly
    /// one hand-over to describe and a second opinion about it is nobody's.
    func settle(_ outcome: FinalStatus.Delivery) {
        lock.withLock {
            guard settled == nil else { return }
            settled = outcome
        }
    }
}
//: @use-case:end dispatch.lifecycle.a_task_the_worker_never_took_is_not_a_success

/// The one open descriptor a live session is held together by, and the thread
/// that feeds it.
///
/// **A thread rather than a task, and off the actor rather than on it.** A pipe
/// holds 64 KiB. A frame larger than that cannot complete while the worker is
/// not draining, so the write is blocked in the kernel — guaranteed, with no
/// sleep and no timing luck. Three obligations fall out of that one fact: a
/// `reply` must still return (or the caller cannot send the next request at
/// all), `cancel` must still be admitted while the write is stuck, and the
/// per-turn bound must be able to expire in the delivery phase. Every one of
/// them fails if this write happens anywhere a caller is waiting.
///
/// A lock and a condition rather than actor isolation, for the reason `Stream`
/// gives one door down: the work arrives from an actor and is performed on a
/// thread that must be able to block, and an actor cannot have a member that
/// blocks.
private final class SessionInput: @unchecked Sendable {
    /// What the thread has been asked to do, in the order it was asked.
    private enum Work {
        case frame(turn: Int, Data)
        /// The conversation is over. EOF is the ending an interactive worker
        /// is owed, and it is queued rather than immediate so it cannot
        /// overtake the turn before it.
        case close
    }

    private let gate = NSCondition()
    private var queue: [Work] = []
    private var settlements: [(turn: Int, settlement: InputTransfer)] = []
    private var abandoned = false
    private var finished = false
    /// The worker's stdin, held as an OBJECT rather than as a descriptor, and
    /// that distinction is where the safety actually comes from.
    ///
    /// Two paths end this writer and only one of them closes anything. A clean
    /// `finish` closes here, on this thread, once. An abandoned session closes
    /// nothing: the thread may be blocked inside a write, and pulling the
    /// descriptor from under it would have it write to whatever number the
    /// kernel hands out next — so the close is left to `FileHandle`'s own
    /// deinit, which runs when this object goes and cannot run while the thread
    /// that captured it is still alive.
    ///
    /// That is still exactly once, but not because a rule says so: it is
    /// because nothing else holds this handle. The guardian's `Pipe` would have
    /// closed the same descriptor when it was released, and holding the object
    /// here is what stops it.
    private let handle: FileHandle

    init(writing handle: FileHandle) {
        self.handle = handle
        // Best effort, and it stays that way: a descriptor that will not take
        // the flag still gets the EPIPE check below. Without it a worker that
        // shut its own stdin takes the whole station down with a signal, which
        // is not a containment defect — it is cowork losing every other
        // dispatch it was holding.
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
        let thread = Thread { [self] in run() }
        thread.name = "cowork.session-input"
        thread.start()
    }

    /// Admit one frame. It returns at once, having promised nothing about
    /// delivery — which is exactly what `reply` acknowledges.
    func deliver(_ frame: Data, asTurn turn: Int) {
        gate.lock()
        defer { gate.unlock() }
        guard !abandoned, !finished else {
            // Nothing is going to carry it. Saying so is the whole discipline:
            // a frame silently dropped would leave a caller believing a message
            // is in flight to a worker that will never see it.
            settlements.append((turn, .fault))
            return
        }
        queue.append(.frame(turn: turn, frame))
        gate.signal()
    }

    /// End the conversation cleanly.
    func close() {
        gate.lock()
        defer { gate.unlock() }
        guard !abandoned, !finished else { return }
        queue.append(.close)
        gate.signal()
    }

    /// The worker is going or gone, so nothing queued will ever be delivered.
    ///
    /// It does not close the descriptor and must not: this may be called while
    /// the thread is blocked inside a write, and the kernel will hand that
    /// number to somebody else. The blocked write ends on its own when the
    /// worker's end goes, which is what the containment is doing.
    func abandon() {
        gate.lock()
        defer { gate.unlock() }
        abandoned = true
        for case let .frame(turn, _) in queue {
            settlements.append((turn, .fault))
        }
        queue.removeAll()
        gate.signal()
    }

    /// What became of each turn's bytes since this was last asked. Taken, so a
    /// settlement is acted on exactly once.
    func takeSettlements() -> [(turn: Int, settlement: InputTransfer)] {
        gate.lock()
        defer { gate.unlock() }
        defer { settlements.removeAll() }
        return settlements
    }

    private func run() {
        while true {
            gate.lock()
            while queue.isEmpty, !abandoned, !finished { gate.wait() }
            if abandoned || finished {
                gate.unlock()
                return
            }
            let work = queue.removeFirst()
            gate.unlock()

            switch work {
            case let .frame(turn, bytes):
                let settlement = write(bytes)
                gate.lock()
                settlements.append((turn, settlement))
                gate.unlock()
            case .close:
                gate.lock()
                finished = true
                gate.unlock()
                try? handle.close()
                return
            }
        }
    }

    /// One whole frame, however many writes the kernel takes it in.
    ///
    /// A short write is not a delivery. Reporting one as complete would lose
    /// the tail of a message larger than a pipe buffer while telling the caller
    /// the worker had it, which is the sharpest form of stating what cowork has
    /// not established.
    private func write(_ frame: Data) -> InputTransfer {
        let descriptor = handle.fileDescriptor
        var remaining = frame
        while !remaining.isEmpty {
            let written = remaining.withUnsafeBytes {
                Darwin.write(descriptor, $0.baseAddress, $0.count)
            }
            if written < 0 {
                if errno == EINTR { continue }
                // EPIPE, or a channel that has gone. Nothing about the WORKER
                // went wrong — it may be alive and may have done its turn —
                // only the channel to it broke, so this is a transfer fault and
                // never a verdict about the work.
                return .fault
            }
            if written == 0 { return .fault }
            remaining.removeFirst(written)
        }
        return .complete
    }
}

private extension Guardian {
    /// How much a final drain will still take. A Darwin pipe holds 64 KiB, so
    /// this is comfortably above any backlog a departed worker can have left —
    /// and finite, so a grandchild writing without pause cannot hold the drain.
    static var backlogBudget: Int { 1 << 20 }

    /// Take whatever is sitting in this pipe right now, and say whether the
    /// stream was seen to end.
    ///
    /// Non-blocking throughout, because the event source may still be reading
    /// the same descriptor: a read that lost the race to it would otherwise
    /// park the caller on a pipe nothing is going to write to again. EOF is
    /// reported only when it was actually read — a pipe that merely went quiet
    /// is a stream that stopped short, and calling that complete would say the
    /// worker had finished speaking when cowork stopped listening.
    ///
    /// The end-of-file it reads goes into the RING as well as into the answer.
    /// This drain and the event source are two readers of one descriptor, and
    /// whichever of them sees the zero-byte read is the one that establishes
    /// how the channel ended — so it records it where the sealer will look.
    static func takeBacklog(from handle: FileHandle, into ring: CaptureRing) -> SawEOF {
        let descriptor = handle.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        if flags >= 0 { _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) }

        var buffer = [UInt8](repeating: 0, count: 65536)
        var remaining = backlogBudget
        while remaining > 0 {
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 0) > 0 else { return ring.sawEOF ? .yes : .no }
            let read = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            // EOF, and the only thing that may be reported as one.
            if read == 0 {
                ring.finish(.eof)
                return .yes
            }
            if read < 0 {
                // A signal delivered mid-read is not an answer about the
                // stream, so it is asked again. Anything else — most plainly
                // the source having taken these bytes first — leaves the end of
                // the stream unproven, which is exactly what `no` says.
                if errno == EINTR { continue }
                return ring.sawEOF ? .yes : .no
            }
            ring.append(Data(buffer[0..<read]))
            remaining -= read
        }
        return ring.sawEOF ? .yes : .no
    }
}
