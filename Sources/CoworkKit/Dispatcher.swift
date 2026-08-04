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
    private let records: DispatchRecords
    private let spawner: Spawner
    private let workspaces: Workspaces

    public init(
        configuration: Configuration,
        records: DispatchRecords,
        spawner: Spawner = ProcessSpawner(),
        workspaces: Workspaces = FileSystemWorkspaces()
    ) {
        self.configuration = configuration
        self.records = records
        self.spawner = spawner
        self.workspaces = workspaces
    }

    public func dispatch(
        task: String,
        backend name: String,
        workspace: Workspace,
        interactive: Bool = false
    ) throws(Failure) -> DispatchID {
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
        // Resolved before the task is disclosed to anything: an unusable grant
        // ends the dispatch rather than handing out authority nobody checked.
        let granted: ResolvedWorkspace?
        do {
            granted = try workspaces.resolve(workspace)
        } catch {
            throw .refused(.unusableWorkspace(because: "\(error)"))
        }

        // Then the record, before the identifier is returned and before
        // anything is spawned.
        let id = DispatchID()
        let written: Durability
        do {
            written = try records.write(DispatchRecord(id: id, backend: name, task: task,
                                                       workspace: granted))
        } catch {
            throw .fault(.persistence("\(error)"))
        }
        switch written {
        case .committed:
            break
        case .installedButNotFlushed:
            // Proceed. The record is on disk and every reader can see it, so
            // the identifier about to be published names something real — and
            // refusing a dispatch whose record is already visible would leave
            // that record behind with nothing coming to finish it. What is
            // unproven is whether it survives a power cut, which is not a
            // reason to refuse work the caller can otherwise have.
            break
        case let .notCommitted(because):
            // Nothing was written down, so nothing may be acknowledged. An
            // identifier handed out here would name a dispatch no reader can
            // find (ADR 016 clause 10).
            throw .fault(.persistence(because))
        }

        // The work itself. This call blocks until the worker is finished — the
        // deviation recorded as decisions-to-audit #1, and the reason there is
        // no window here in which a caller holds an identifier for a record
        // that still says running.
        // Queued until here. The task is about to be handed over, so the record
        // stops saying "nothing has this yet" — a crash from this point on
        // means a worker may already have done some of the work.
        //
        // A fault rather than a swallowed error, and safe to fault on: nothing
        // has been spawned yet, so the record staying `queued` is the truth.
        // Marking the moment and then failing to record it would leave a
        // dispatch whose state cannot be trusted either way.
        let handedOver: Durability
        do {
            handedOver = try records.start(id)
        } catch {
            throw .fault(.persistence("\(error)"))
        }
        switch handedOver {
        case .committed:
            break
        case let .installedButNotFlushed(_, because):
            // Refused, unlike the write above, and for the reason the two
            // moments differ: no task has been delivered yet, so nobody is
            // doing work this refusal wastes. Spawning on an unproven hand-over
            // risks the opposite — a worker that ran against a record a crash
            // would leave saying `queued`, which is work nobody can account
            // for. What it leaves behind is a record saying `running` with no
            // worker; restoring that durably is reconciliation's job, and
            // reconciliation does not exist yet.
            throw .fault(.persistence(because))
        case let .notCommitted(because):
            // Refused BEFORE the worker gets the task. A record still claiming
            // `queued` is the truth while nothing has been spawned; marking the
            // moment and failing to record it would leave a dispatch whose
            // state cannot be trusted either way.
            throw .fault(.persistence(because))
        }

        // One door in, one dispatch wide, and gone before this call returns
        // (ADR 026 clauses 3 and 4). A channel that outlived its run would leave
        // a statement for a later dispatch to read as its own.
        let channel = DeclarationChannel.made()
        defer { channel?.remove() }

        let run: CompletedRun
        do {
            run = try spawner.run(Invocation.building(task, with: backend, in: granted),
                                  in: granted, within: backend.bound, markedAs: id,
                                  offering: channel)
        } catch {
            // A worker that never started still ended. Settling it failed is
            // what stops a record sitting at running forever, waiting for
            // something that will never come back to finish it.
            let ending: Durability
            do {
                ending = try records.settle(id, as: Verdict(state: .failed,
                                                            diagnostics: ["cli.did-not-start",
                                                                          "\(error)"],
                                                            strength: .exitCodeOnly))
            } catch let persistence {
                // Both failed. Neither is allowed to hide the other: the spawn
                // is what the caller asked about, and the unrecorded ending is
                // what will mislead them afterwards.
                throw .fault(.spawnAndCouldNotRecord(spawn: "\(error)",
                                                     persistence: "\(persistence)"))
            }
            switch ending {
            case .committed:
                break
            case .installedButNotFlushed:
                // The ending is visible, which is what stops the record sitting
                // at running forever. Unproven durability does not make the
                // spawn failure any less the answer the caller is owed.
                break
            case let .notCommitted(because):
                // No ending was written at all, so the record still says
                // running and nothing is coming back to finish it — the same
                // situation a throw here describes, and it is reported the same
                // way rather than hidden behind the spawn failure alone.
                throw .fault(.spawnAndCouldNotRecord(spawn: "\(error)", persistence: because))
            }
            throw .fault(.spawn("\(error)"))
        }

        // A worker that failed is not cowork failing: the dispatch did its job
        // exactly, and the verdict is what it came to. Only being unable to
        // WRITE that down is a fault.
        // The verdict AND what the worker said. Keeping only the verdict is
        // what made this tool unusable for its own purpose: a caller learned
        // whether a job worked and never what it produced.
        // Read once the worker has gone, so a statement written mid-run and
        // then withdrawn cannot be caught half-written.
        var declared: WorkerDeclaration?
        var unreadable: String?
        switch channel?.read() ?? .none {
        case .declared(let statement): declared = statement
        case .refused(let why): unreadable = why
        case .none: break
        }

        let settled: Durability
        do {
            var verdict = Verdict.of(run, declaring: declared)
            // Never allowed to vanish. A declaration cowork could not attribute
            // is a fact about this run, and reporting the ending without it
            // would present a broken or contested channel as a quiet one
            // (ADR 026 clause 9).
            if let unreadable {
                verdict = Verdict(state: verdict.state,
                                  diagnostics: verdict.diagnostics + [unreadable],
                                  strength: verdict.strength)
            }
            settled = try records.settle(id, as: verdict,
                                         with: RetainedOutput(standardOutput: run.standardOutput,
                                                              standardError: run.standardError))
        } catch {
            throw .fault(.persistence("\(error)"))
        }
        switch settled {
        case .committed:
            break
        case .installedButNotFlushed:
            // Proceed. The ending is visible to every reader, and an ending
            // that is visible must be true — so the caller is told the verdict
            // rather than a fault about a flush. What is unproven is whether it
            // survives the machine dying, and a later reader can establish that
            // for itself from the marker rather than being told nothing.
            break
        case let .notCommitted(because):
            // The work was done and its ending was not written down. Reporting
            // success here would leave a record saying running with nothing
            // coming back to finish it, and a caller who believes the job is
            // accounted for (ADR 016 clause 10).
            throw .fault(.persistence(because))
        }

        return id
    }
}
