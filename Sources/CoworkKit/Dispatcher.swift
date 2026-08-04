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

        // Then the record, before the identifier is returned and before
        // anything is spawned. An identifier published on the strength of a
        // write that did not happen names a dispatch no reader can find
        // (ADR 016 clause 10), so the registry throws rather than answering.
        let id: DispatchID
        do {
            id = try await registry.admit(DispatchRecord(id: DispatchID(), backend: name,
                                                         task: task, workspace: granted))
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

        let guardian = Guardian(invocation: Invocation.building(task, with: backend, in: granted),
                                workspace: granted, bound: backend.bound, mark: id,
                                channel: channel, control: control, events: events())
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
        Task {
            // The channel goes with the run, whichever way it ends. A statement
            // left behind is one a later dispatch could read as its own.
            defer { channel?.remove() }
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
