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
public struct FinalStatus: Equatable, Sendable {
    /// How the worker ended, as the reap reported it.
    public let exit: ExitStatus
    /// True when cowork stopped this worker because its total ceiling passed,
    /// rather than the worker ending on its own account.
    public let reachedDeadline: Bool
    /// What cowork can honestly say about anything the worker left running.
    /// Never better than `unchecked` on a path that killed a group: a helper
    /// that escaped into another group survives the kill, and this build has no
    /// discovery that could prove otherwise.
    public let containment: Containment
}

/// One worker, one owner, one reap.
///
/// The pid-reuse defence works only because a single scope runs the whole
/// sequence in order: observe without reaping, kill the group while the zombie
/// still reserves its number, then reap. Split those between two components and
/// the identifier can be freed before the last signal, which then lands on
/// whatever process was given it next.
///
/// **An actor alone does not achieve this.** Actors are re-entrant at their OWN
/// suspension points, so a `terminate()` awaiting its grace period lets an exit
/// notice — and every other caller — run underneath it and walk toward the same
/// reap. What holds the invariant is the phase below: the transition into
/// `reaped` happens in one turn with no suspension inside it, and whoever makes
/// that transition is the only path that reaps. Everything else reads the phase
/// and defers to what it finds.
///
/// Nothing in this build constructs one from the production composition root.
/// It is built and raced first, and switched on afterwards.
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
        case reaped(FinalStatus)
    }

    private let invocation: Invocation
    private let workspace: ResolvedWorkspace?
    private let bound: ExecutionBound
    private let mark: DispatchID?
    private let channel: DeclarationChannel?
    private let control: any ProcessControl
    private let events: any ProcessEventSource

    private var phase: Phase = .notSpawned

    /// When this worker's total ceiling passes. Measured from the spawn and not
    /// from whenever somebody got round to waiting, because the bound is wall
    /// time the WORKER has had (ADR 019 clause 4) — anchoring it at the wait
    /// would hand a late caller a fresh hour.
    private var deadline: ContinuousClock.Instant?

    /// The worker's three handles, held for the whole run.
    ///
    /// Held rather than dropped: releasing a `Pipe` closes the read ends, and
    /// the worker's next write to a closed pipe kills it. They are closed at the
    /// reap, where the run is genuinely over.
    private var stdio: (input: Pipe, output: Pipe, errors: Pipe)?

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
                mark: DispatchID?, channel: DeclarationChannel?,
                control: any ProcessControl, events: any ProcessEventSource) {
        self.invocation = invocation
        self.workspace = workspace
        self.bound = bound
        self.mark = mark
        self.channel = channel
        self.control = control
        self.events = events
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
        case .notSpawned, .preventedBefore, .reaped: nil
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
        case .live, .exitObserved, .terminating, .reaped:
            throw Refusal.alreadyStarted
        }

        let handles = (input: Pipe(), output: Pipe(), errors: Pipe())
        let environment = ChildEnvironment.built(declaring: invocation.environment,
                                                 marking: mark, offering: channel)
        let pid = try control.spawn(invocation, in: workspace, environment: environment,
                                    stdio: handles)

        // The child owns its ends now. A parent still holding them is an output
        // pipe that never reaches EOF for us.
        try? handles.output.fileHandleForWriting.close()
        try? handles.errors.fileHandleForWriting.close()
        // Closed at once, because nothing in this build writes a task to a
        // worker's stdin. A worker that reads its own stdin must reach EOF
        // rather than wait for a write that is not coming; the delivery of a
        // task on this handle arrives with the transcript path, and until then
        // an open handle would be a worker hung on nothing.
        try? handles.input.fileHandleForWriting.close()
        try? handles.input.fileHandleForReading.close()
        stdio = handles

        let identity = Identity(pid: pid, group: pid)
        phase = .live(identity)
        deadline = .now + bound.total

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
            return conclude(identity, reachedDeadline: false).containment
        case .terminating:
            // Somebody is already carrying out an ending. A second SIGTERM
            // would buy nothing and a second reap would be the defect this
            // whole type exists to prevent, so this waits for theirs.
            return await awaitingSomebodyElsesEnding()
        case let .live(identity):
            return await stop(identity, cause, becauseDeadlinePassed: false).containment
        }
    }

    /// Wait for this worker to be finished with, and report what it produced.
    ///
    /// This is the ordinary path, and it owns the ceiling: when the total bound
    /// passes with the worker still running, this is what stops it.
    public func settled() async -> CompletedRun {
        while true {
            switch phase {
            case .notSpawned, .preventedBefore:
                // No child ever existed, so there is nothing to report about
                // one. The ending itself belongs to whoever claimed it.
                return Self.nothingRan
            case let .reaped(final):
                return Self.report(final)
            case let .exitObserved(identity, _):
                // Concluded here, in this turn. There is no `await` between
                // reading this phase and the transition into `reaped` inside
                // `conclude`, which is what stops a second caller reading the
                // same phase and reaping as well.
                return Self.report(conclude(identity, reachedDeadline: false))
            case .terminating:
                await waitForChange(orAfter: nil)
                // RE-CHECKED, never assumed. The wait above is a suspension
                // point, and the phase this loop reads next is whatever the
                // ending that woke it left behind.
                continue
            case let .live(identity):
                guard let deadline, ContinuousClock.now >= deadline else {
                    await waitForChange(orAfter: remainingTime())
                    // RE-CHECKED for the same reason: an exit notice, a
                    // cancellation, or the ceiling may have run while this was
                    // suspended, and the phase decides which.
                    continue
                }
                // The ceiling passed. `stop` asks the child before it claims
                // anything — see the note there about which fact "first result
                // wins" actually answers.
                return Self.report(await stop(identity, .timedOut,
                                              becauseDeadlinePassed: true))
            }
        }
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
            return conclude(identity, reachedDeadline: false)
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
        return conclude(identity, reachedDeadline: becauseDeadlinePassed)
    }

    /// Kill the group, take the ending, and free the identifier. **The only path
    /// that reaps.**
    ///
    /// Deliberately synchronous from end to end. There is no suspension between
    /// the group kill and the reap, so nothing can run in that gap — which is
    /// what makes "the group is signalled while its leader is still un-reaped"
    /// an invariant rather than a hope. The transition into `reaped` happens in
    /// the same turn, so every other path finds the run already over.
    private func conclude(_ identity: Identity, reachedDeadline: Bool) -> FinalStatus {
        // Everything the worker started goes now, while the un-reaped leader
        // still reserves the number being signalled. A grandchild outliving its
        // parent shell is the ordinary shape of an agent CLI, which is why the
        // GROUP is what goes rather than the child.
        _ = control.signalGroup(identity.group, SIGKILL)

        var exit = ExitStatus.unreported
        // `unchecked`, never anything better. The group was signalled, not
        // surveyed: a helper that escaped into another group survives the kill,
        // and this build has no discovery that could prove it did not
        // (ADR 001 clause 7).
        var containment = Containment.unchecked
        do {
            exit = ExitStatus(waitStatus: try control.reap(identity.pid))
        } catch {
            // A reap that failed means cowork cannot say the leader is gone.
            // Reporting anything else would vouch for containment nobody
            // established.
            containment = .fault
        }

        // Registration outlives the thing it watches — a descriptor is closed
        // and its number handed to somebody else — so a source nobody stopped is
        // a handler running on a stranger's bytes.
        events.stop()
        try? stdio?.output.fileHandleForReading.close()
        try? stdio?.errors.fileHandleForReading.close()
        stdio = nil

        let final = FinalStatus(exit: exit, reachedDeadline: reachedDeadline,
                                containment: containment)
        phase = .reaped(final)
        wakeEveryone()
        return final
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
            if case let .reaped(final) = phase { return final.containment }
            guard case .terminating = phase else {
                // The termination gave the worker up without reaping it, which
                // nothing does today. Claiming containment cowork did not
                // establish would be worse than saying nothing.
                return .unchecked
            }
            await waitForChange(orAfter: nil)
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
    /// The transcripts are empty because nothing in this build reads the
    /// worker's pipes: the guardian decides ENDINGS here, and the readers that
    /// fill these arrive with the transcript path. Empty is what cowork has,
    /// not a claim that the worker said nothing.
    private static func report(_ final: FinalStatus) -> CompletedRun {
        CompletedRun(exitStatus: final.exit.code,
                     standardOutput: Transcript(text: ""),
                     standardError: Transcript(text: ""),
                     terminatedBySignal: final.exit.wasSignalled,
                     reachedDeadline: final.reachedDeadline)
    }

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
