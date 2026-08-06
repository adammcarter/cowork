import Foundation

/// The meaning of `dispatch`: start one dispatch against the explicitly named
/// visible backend, or say honestly why not (ADR 016).
public struct Dispatcher: Sendable {

    /// A dispatch that did not happen is either refused or faulted, and the
    /// difference matters: a refusal is the caller's to correct, a fault is
    /// cowork failing at its own job. Neither is ever an acknowledgement.
    public enum Failure: Error, Equatable, Sendable {

        /// The call was wrong, and nothing was attempted.
        public enum Refusal: Equatable, Sendable {
            case emptyTask
            case noSuchBackend(named: String, configured: [String])
            /// Configured globally, hidden from this project by its profile
            /// selection. Named separately from `noSuchBackend` because they
            /// have different fixes: one is a typo, the other is a decision
            /// somebody made about this project.
            case maskedBackend(named: String, visible: [String])
            /// In the user's own configuration, and this build cannot run it.
            /// Never reported as absent — cowork does not deny things the user
            /// can see in their own file.
            case backendNotRunnable(named: String, because: String)
            case unusableConfiguration(String)
            case unrepresentableArgument
            case unusableWorkspace(because: String)
            /// Asked for a conversation against a row that selects no session
            /// driver. Refused BY NAME, which is what ADR 016 clause 4 requires
            /// of any unsupported operation: the alternative is the silent
            /// degradation where a caller asks for a conversation, is handed an
            /// ordinary one-shot dispatch and an identifier, and never learns
            /// the difference.
            case interactiveNotSupported(named: String)
            /// The row selects a driver no reviewed registry holds. The
            /// registry is CLOSED, so this comes from membership and never from
            /// a syntax check a plausible name would pass.
            case sessionDriverNotReviewed(named: String, driver: String, reviewed: [String])
        }

        /// Cowork could not do its part. The caller did nothing wrong.
        public enum Fault: Equatable, Sendable {
            case persistence(String)
            case spawn(String)
            /// The worker could not be started AND its ending could not be
            /// written down. Both, because they are independent facts and the
            /// second is the more serious of the two: a caller told only about
            /// the spawn would not know that `status` is about to go on
            /// claiming a worker that never existed is still running.
            case spawnAndCouldNotRecord(spawn: String, persistence: String)
        }

        case refused(Refusal)
        case fault(Fault)

        /// One stable word a client can branch on.
        ///
        /// The transport has only "this is an error", so without this the
        /// difference between "your request was wrong" and "cowork broke"
        /// survives only in English prose nobody can reliably parse. It is
        /// here rather than in the MCP layer because it is the same
        /// distinction the ADRs draw, not a presentation choice.
        public var kind: String {
            switch self {
            case .refused: "refused"
            case .fault: "fault"
            }
        }

        public var message: String {
            switch self {
            case .refused(.emptyTask):
                "empty task"
            case let .refused(.noSuchBackend(named, configured)):
                "no such backend: \(named). Configured backends: \(configured.joined(separator: ", "))"
            case let .refused(.maskedBackend(named, visible)):
                """
                backend not available to this project: \(named). It is configured \
                globally but the selected profiles do not include it. Available \
                here: \(visible.joined(separator: ", "))
                """
            case let .refused(.backendNotRunnable(named, because)):
                """
                backend cannot be run by this build: \(named) (\(because)). The row \
                is in your configuration; what is missing is a way to run it.
                """
            case let .refused(.unusableConfiguration(detail)):
                "the configuration could not be resolved: \(detail)"
            case .refused(.unrepresentableArgument):
                "an argument contains a NUL byte, which argv cannot carry"
            case let .refused(.interactiveNotSupported(named)):
                """
                interactive is not something \(named) can do: the row selects no reviewed \
                session driver, so it holds no conversation. Dispatch it one-shot, or give \
                the row a [cli.\(named).session] driver a reviewed registry holds.
                """
            case let .refused(.sessionDriverNotReviewed(named, driver, reviewed)):
                """
                interactive is refused for \(named): \(driver) is not a reviewed session \
                driver, and the registry is closed — a plausible name is not a reviewed one. \
                Reviewed drivers: \(reviewed.joined(separator: ", "))
                """
            case let .refused(.unusableWorkspace(because)):
                "unusable workspace: \(because)"
            case let .fault(.persistence(detail)):
                "the dispatch could not be recorded: \(detail)"
            case let .fault(.spawn(detail)):
                "the worker could not be started: \(detail)"
            case let .fault(.spawnAndCouldNotRecord(spawn, persistence)):
                """
                the worker could not be started: \(spawn). The dispatch could \
                also not be marked as ended: \(persistence) — so its record \
                still says running, and nothing is coming back to finish it.
                """
            }
        }
    }

    private let configuration: Configuration
    /// The one authority over every record this dispatcher writes. It admits
    /// the dispatch, decides whether it may launch, and owns every ending after
    /// that — which is what stops a dispatch having two things able to say how
    /// it finished (ADR 018 clauses 4 and 5).
    private let registry: Registry
    private let control: any ProcessControl
    /// A FRESH delivery for each dispatch, which is why this is a factory and
    /// not one source. A guardian gives its source up when its run ends, and a
    /// shared one given up that way would stop the deliveries every other live
    /// dispatch is still waiting on — one worker finishing would silence the
    /// rest.
    private let events: @Sendable () -> any ProcessEventSource
    private let workspaces: Workspaces
    /// What every live capture this dispatcher starts may hold between them.
    ///
    /// One per dispatcher rather than one per process, because it is the same
    /// scope the configuration snapshot has: the budget comes off the snapshot,
    /// and a shared global would mean one test's dispatches spending another's
    /// commitment.
    private let liveMemory: LiveCaptureMemory

    public init(
        configuration: Configuration,
        registry: Registry,
        control: any ProcessControl = RealProcessControl(),
        events: @escaping @Sendable () -> any ProcessEventSource = { RealProcessEventSource() },
        workspaces: Workspaces = FileSystemWorkspaces()
    ) {
        self.configuration = configuration
        self.registry = registry
        self.control = control
        self.events = events
        self.workspaces = workspaces
        liveMemory = LiveCaptureMemory(total: configuration.retention.liveBytesTotal)
    }

    /// Start one dispatch and answer with the identifier that names it.
    ///
    /// It returns while the worker is still going. The caller holds an
    /// identifier for live work, reads it with `status`, waits for it with
    /// `wait` and stops it with `cancel` — none of which was reachable while
    /// this call blocked for the worker's whole life.
//: @use-case:dispatch.start.identifier_returns_while_the_work_runs_elsewhere
    public func dispatch(
        task: String,
        backend name: String,
        workspace: Workspace,
        interactive: Bool = false
    ) async throws(Failure) -> DispatchID {
        // Refusals first: every one of them happens before any side effect.

        // A NUL ends a C string, so an argument carrying one reaches the child
        // truncated — and a truncated executable path is a different program.
        guard !task.contains("\u{0}"), !name.contains("\u{0}") else {
            throw .refused(.unrepresentableArgument)
        }
        guard !task.isEmpty else {
            throw .refused(.emptyTask)
        }
        // What this project may name at all. A masked backend is refused here,
        // before anything else looks at it, and never appears among the
        // alternatives offered for a typo (ADR 011 clause 10).
        let visible: Set<String>?
        do {
            visible = try configuration.visibleCLIBackends()
        } catch {
            throw .refused(.unusableConfiguration("\(error)"))
        }
        let offered = configuration.backends.keys
            .filter { visible?.contains($0) ?? true }
            .sorted()

        if let visible, !visible.contains(name),
           configuration.backends[name] != nil || configuration.unrunnableBackends[name] != nil {
            throw .refused(.maskedBackend(named: name, visible: offered))
        }
        if let because = configuration.unrunnableBackends[name] {
            throw .refused(.backendNotRunnable(named: name, because: because))
        }
        guard let backend = configuration.backends[name] else {
            throw .refused(.noSuchBackend(named: name, configured: offered))
        }
        // Before the workspace is opened, before the record is written and
        // before anything is spawned. Obligation 7: the refusal comes ahead of
        // every side effect, and `list` coming back empty is not enough to
        // prove that — a build that spawned the backend, watched a session
        // handshake fail and then refused would have run the user's agent.
        var driver: SessionDriver?
        if interactive {
            guard let selection = backend.session else {
                throw .refused(.interactiveNotSupported(named: name))
            }
            guard let reviewed = SessionDriver.named(selection.driver) else {
                throw .refused(.sessionDriverNotReviewed(
                    named: name, driver: selection.driver,
                    reviewed: SessionDriver.reviewed.map(\.identifier)))
            }
            driver = reviewed
        }
        // Resolved before the task is disclosed to anything: a grant cowork
        // cannot open ends the dispatch rather than starting a worker somewhere
        // nobody named.
        let granted: ResolvedWorkspace?
        do {
            granted = try workspaces.resolve(workspace)
        } catch {
            throw .refused(.unusableWorkspace(because: "\(error)"))
        }
        // The grant holds a directory open from here, and this call is what
        // gives it up — on every way out, including the ones that never reach a
        // spawn. It cannot be released any earlier: `posix_spawn` reads the
        // descriptor as it runs and fails with `EBADF` on one already closed.
        // It must not be released any later either: a resident server that let
        // one directory go per dispatch runs out of descriptors and then
        // refuses every dispatch, for a reason nothing in the record explains.
        defer { granted?.directory?.close() }

        // The rings, committed against the machine-wide bound BEFORE the record
        // is written and long before anything is spawned. A per-source bound
        // multiplied by an unbounded dispatch count is not a process bound
        // (round 5, finding 7), and a supervisor killed for memory erases every
        // volatile ring it is holding and interferes with every unrelated
        // dispatch it is watching.
        //
        // A dispatch that cannot be given its rings runs with capture
        // explicitly OFF and says so in its own record. Silently giving it a
        // smaller ring is the one answer forbidden: the caller would believe
        // they have a transcript coming and get a shorter one, with nothing
        // anywhere to say which.
        let ringBytes = configuration.retention.liveBytesPerSource
        let commitment = ringBytes * 2
        let capturing = liveMemory.admit(commitment)
        // Given back on every path out of here, including the ones that never
        // reach a spawn. A commitment nobody released is a machine that
        // gradually stops capturing anything.
        var holdingCommitment = capturing
        defer { if holdingCommitment { liveMemory.release(commitment) } }

        // Then the record, before the identifier is returned and before
        // anything is spawned. An identifier published on the strength of a
        // write that did not happen names a dispatch no reader can find
        // (ADR 016 clause 10), so the registry throws rather than answering.
        let id: DispatchID
        do {
            // The driver is FROZEN into the record at its birth, so a
            // configuration reload cannot change a live session's protocol
            // underneath it — the same discipline as the configuration
            // snapshot, one layer down. A second cowork asked about this
            // dispatch reads it off the record rather than out of its own file.
            id = try await registry.admit(
                DispatchRecord(id: DispatchID(), backend: name, task: task, workspace: granted,
                               session: driver.map { LiveSession(driver: $0) },
                               capture: capturing ? .active
                                   : .disabled(reason: "resource_limit")))
        } catch {
            throw .fault(.persistence("\(error)"))
        }

        // One door in, one dispatch wide (ADR 026 clauses 3 and 4). It is
        // removed by whichever path finishes with this worker rather than on the
        // way out of this call: the worker now outlives the call, and taking the
        // channel away underneath it would shut the door while it was still
        // being handed the key.
        let channel = DeclarationChannel.made()

        let token: LaunchToken
        switch await registry.authorizeLaunch(id) {
        case let .proceed(authorised, _):
            token = authorised
        case .terminal:
            // An ending won before anything could be launched: a cancellation
            // that got in first, or a shutdown that will not supervise what it
            // cannot hold. The identifier still names a real record, so it is
            // handed back and the ending is read from `status` — refusing here
            // would deny a dispatch that demonstrably exists.
            channel?.remove()
            return id
        case let .persistenceFault(because):
            // Nothing spawns on an authorisation nobody wrote down: a worker
            // running on one is work nothing can later account for.
            channel?.remove()
            throw .fault(.persistence(because))
        }

        // The initial task is turn 1, explicitly, and the driver carries it as
        // a frame like every later turn. So the invocation's own stdin is left
        // out of an interactive launch entirely: a task written raw and then
        // framed would be the message twice, and a task written raw alone would
        // be a frame the worker's parser cannot read.
        let conversation = driver.flatMap { driver -> Guardian.Conversation? in
            guard let channel else { return nil }
            return Guardian.Conversation(driver: driver,
                                         bounds: backend.session?.bounds ?? .default,
                                         journal: channel.turnFile, token: channel.token,
                                         firstTurn: task)
        }
        let guardian = Guardian(invocation: Invocation.building(task, with: backend, in: granted),
                                workspace: granted, bound: backend.bound, mark: id,
                                channel: channel, control: control, events: events(),
                                conversation: conversation,
                                // Zero is capture OFF, and it is the SAME zero
                                // the record already says out loud. A ring of
                                // no bytes accepts every byte and keeps none,
                                // so the count it reports is still true.
                                ringBytes: capturing ? ringBytes : 0)
        do {
            try await guardian.start()
        } catch {
            // A worker that never started still ended. Recording that is what
            // stops a record sitting at `launching` for ever, waiting for
            // something that will never come back to finish it.
            let ending = await registry.observedLaunchFailure(id, because: "\(error)")
            channel?.remove()
            if case let .persistenceFault(persistence) = ending {
                // Both failed. Neither is allowed to hide the other: the spawn
                // is what the caller asked about, and the unrecorded ending is
                // what will mislead them afterwards.
                throw .fault(.spawnAndCouldNotRecord(spawn: "\(error)", persistence: persistence))
            }
            throw .fault(.spawn("\(error)"))
        }

        // Handed over the instant a worker exists, and BEFORE the registration.
        // Between authorising the launch and this line the registry could not
        // see the worker it had permitted: an ending claimed in that window
        // found no guardian and stopped nothing, and a shutdown walked straight
        // past a live dispatch — so cowork exited reporting a clean drain with
        // its worker still running. What remains of the window is
        // authorisation to spawn-return, where nothing has been reaped and
        // nothing written.
        await registry.attach(guardian, to: id)

        switch await registry.registerSpawn(id, token: token) {
        case .continue:
            break
        case let .terminateBecause(ending):
            // An ending won while the guardian was inside the spawn syscall, or
            // in the window before it. The spawn cannot be un-made, so the
            // registry carries the ending out on the guardian it now holds:
            // the worker is stopped and what that produced — containment,
            // transcript, EOF — is written down as this ending's evidence.
            await registry.carryOutStandingEnding(id, because: ending)
            channel?.remove()
            return id
        case let .containBecauseRegistrationFailed(why):
            // A process exists that cowork could not write down. The ending is
            // claimed BEFORE the signal (ADR 018 clause 7), so the exit cowork's
            // own kill produces cannot be published as the worker's failure —
            // and the registry does the killing, so its result reaches the
            // record rather than being discarded.
            await registry.observedLaunchFailure(id, because: why)
            channel?.remove()
            throw .fault(.spawn(why))
        }

        // Neither the ceiling nor the ending is waited for here, and that is the
        // point of this milestone. Both arrive long after this call has
        // answered, and holding the caller for either is what made `cancel`,
        // `wait` and a second concurrent dispatch unreachable.
        //
        // The ceiling is the registry's to hold rather than a bare task started
        // here. A task this dispatcher spawns is one nothing can call off, so
        // every worker that finishes early — which is nearly all of them —
        // would leave an hour-long sleep behind it.
        await registry.beginSupervisingDeadline(of: id)
        // And the conversation, if there is one. Beside the ceiling rather than
        // inside it: they enforce different things, and the session's three
        // bounds have to go on being measured while the dispatch ceiling is
        // still nowhere near.
        await registry.beginSupervisingSession(of: id)
        // The run now outlives this call, so the commitment travels with it
        // rather than being given back on the way out of here.
        holdingCommitment = false
        let liveMemory = liveMemory
        Task {
            // The channel goes with the run, whichever way it ends. A statement
            // left behind is one a later dispatch could read as its own.
            defer { channel?.remove() }
            // And so does the ring, released once the run is genuinely over.
            // The rings are given up in the guardian's own relinquish, which
            // has happened by the time `settled()` answers — so what is
            // released here is the accounting for memory that has already gone.
            defer { if capturing { liveMemory.release(commitment) } }
            _ = await guardian.settled()
            guard let final = await guardian.completion else {
                // No child was ever reaped, so there is no ending to submit.
                // Whoever prevented the launch holds the ending already.
                return
            }
            // Submitted, never committed. What this exit MEANS is the registry's
            // to decide, and a worker cowork itself stopped has an ending
            // already standing for this to lose to (ADR 018 clauses 4 and 5).
            await registry.observed(id, exit: final.exit)
        }

        return id
    }
}
