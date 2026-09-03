import Darwin
import Foundation

/// Watches the workers that outlived the cowork which started them, and settles
/// their records through the ordinary path.
///
/// **It exists because a detached worker has no exit notice to subscribe to.**
/// `kqueue`'s process filter and every other arrival mechanism in this codebase
/// watch a CHILD; an adopted worker is somebody else's child — its parent is
/// gone, so the kernel has reparented it to `launchd` — and the only thing left
/// to ask is whether the process is still there. So this polls, and it polls
/// through `identity(of:)` rather than `kill(pid, 0)`, which is the codebase's
/// own liveness contract and the reason a corpse is not mistaken for a worker.
///
/// **The reused-pid guard runs on every pass and not once.** Adoption checked
/// the start time to decide the worker was this dispatch's; a poll that then
/// compared only the number would, on the pass after the worker exits, be asking
/// about whatever process the kernel handed the number to next — and would go on
/// waiting for a stranger to finish.
///
/// Everything after the wait is not this type's business. It builds a guardian,
/// hands it the worker, and lets the ordinary settlement path decide what the
/// ending means — because an adopted run must not be a second kind of run with a
/// second answer for what a verdict is.
public struct DetachedObserver: Sendable {
    private let registry: Registry
    private let records: any DispatchRecords
    private let control: any ProcessControl
    private let events: @Sendable () -> any ProcessEventSource
    private let discovery: any ProcessDiscovery
    private let root: URL
    private let beat: Duration

    /// How often a worker nobody can be notified about is looked at.
    ///
    /// Half a second, and the number is a trade rather than a guess: an adopted
    /// worker's ending is already late by however long its cowork was down, so
    /// sub-second precision buys nothing a caller can perceive, and the cost of
    /// each pass is one `proc_pidinfo` per adopted record. A machine that
    /// adopted a hundred workers spends two hundred cheap syscalls a second on
    /// them, which is the same order as the live mirror's own beat.
    public static let beat = Duration.milliseconds(500)

    public init(registry: Registry, records: any DispatchRecords,
                control: any ProcessControl,
                events: @escaping @Sendable () -> any ProcessEventSource,
                discovery: any ProcessDiscovery, root: URL,
                beat: Duration = DetachedObserver.beat) {
        self.registry = registry
        self.records = records
        self.control = control
        self.events = events
        self.discovery = discovery
        self.root = root
        self.beat = beat
    }

    /// Settle every adopted run that is ALREADY OVER, and hand back the ones
    /// still running.
    ///
    /// **The split is the difference between a record that settles and one that
    /// never does.** A worker that finished while nobody was watching has left
    /// everything behind it — the transcript in its files, the ending in the one
    /// its wrapper wrote — so there is nothing to wait for and no reason to
    /// defer: settling it is a bounded read and a write, and it belongs in the
    /// startup beside the owner-loss sweep that settles every other abandoned
    /// record. Deferred to a background task instead, it settles only if this
    /// process happens to live long enough afterwards — and a cowork answering
    /// one question and leaving does not. Measured: the record stayed `running`
    /// through server after server, each adopting it and exiting before its own
    /// task ran.
    ///
    /// A worker still RUNNING is the opposite case and gets the opposite
    /// treatment: it may have hours left, and nothing about serving the first
    /// tool should wait for it.
    public func settlingWhatIsOver(_ adoptable: [Ownership.Adoptable]) async
        -> [Ownership.Adoptable] {
        var running: [Ownership.Adoptable] = []
        for taken in adoptable {
            // Asked of the kernel once, here. A worker that ends between this
            // question and the observer below is not lost — the observer's own
            // first poll finds it gone and settles it exactly the same way.
            if discovery.identity(of: taken.worker.pid)
                .map({ taken.worker.isStill($0) }) == true {
                running.append(taken)
                continue
            }
            await observe(taken)
        }
        return running
    }

    /// Take on every adopted record, each in its own task.
    ///
    /// One task each rather than one loop over all of them, because they are
    /// independent runs: a worker that takes an hour must not hold up the
    /// settlement of one that finished before this cowork even started.
    public func observe(_ adoptable: [Ownership.Adoptable]) async {
        await withTaskGroup(of: Void.self) { group in
            for taken in adoptable {
                group.addTask { await observe(taken) }
            }
        }
    }

    /// One adopted record, from taking it on to its settled ending.
    public func observe(_ taken: Ownership.Adoptable) async {
        guard let record = try? records.record(taken.id) else { return }
        let sinks = DetachedSinks.of(taken.id, under: root,
                                     task: false)
        let guardian = Guardian(
            // The invocation is not used — nothing is spawned — but a guardian
            // is built around one, and this names the row honestly rather than
            // inventing a command that was never run.
            invocation: Invocation(executable: "/nonexistent", arguments: []),
            workspace: nil,
            // NO bound here, and the absence is deliberate. The ceiling this run
            // is under was anchored at a spawn in a process that has died, and a
            // fresh `ExecutionBound` would start counting again from now —
            // granting the worker a whole new ceiling, which is the exact defect
            // measuring from the spawn exists to prevent. Whether it has already
            // passed is asked of the wall clock, below, once.
            bound: .unbounded,
            mark: taken.id,
            // THE WORKER'S OWN STATEMENT, reopened from where it was written.
            // A worker that declares it is BLOCKED and then exits zero is
            // `blocked`, not `succeeded` — absent a declaration a clean exit is
            // a success, so an adopter passing no channel here would publish
            // one, and the caller would never learn the work stopped for want
            // of a grant.
            //
            // It is readable at all only because a detached run's channel lives
            // under the records store rather than in a temporary directory
            // named after a pid that no longer exists, and because the secret it
            // is sealed with was written into the record. `nil` for a record
            // carrying no token, which is every run whose channel could not be
            // made.
            channel: taken.declarationToken.map {
                DeclarationChannel(directory: DetachedSinks.directory(of: taken.id, under: root)
                    .appendingPathComponent("declare"), token: $0)
            },
            control: control, events: events(),
            discovery: discovery,
            // The row's rules, off the RECORD. What admitted this launch is
            // what judges its ending — this process's configuration may have
            // moved since, or may not hold the row at all. A record that names
            // none is judged by its exit code, which is what it ran under.
            verdictRule: record.verdictRule ?? .exitCode,
            outputKind: record.outputKind ?? .raw,
            detached: sinks)
        do {
            try await guardian.adopt(taken.worker, deadline: taken.deadline)
        } catch {
            return
        }
        await registry.attach(guardian, to: taken.id)

        // THE BOUND, RETROACTIVELY. A worker whose ceiling passed while nobody
        // was watching is stopped now rather than granted the time its
        // supervisor's death happened to buy it — and it is stopped BEFORE the
        // wait, so the wait is not the thing that outlives the bound.
        if await guardian.adoptedRunIsPastItsBound() {
            await registry.carryOutStandingEnding(taken.id, because: .timedOut)
            return
        }

        while await guardian.adoptedWorkerIsStillThere() {
            try? await Task.sleep(for: beat)
            // The ceiling is re-asked on every pass, so a worker that runs past
            // it while THIS cowork is watching is stopped by this cowork, not
            // left until some later one adopts it again.
            if await guardian.adoptedRunIsPastItsBound() {
                await registry.carryOutStandingEnding(taken.id, because: .timedOut)
                return
            }
        }

        // The worker is gone. What it ended as is read off the file its own
        // wrapper wrote, its transcript off the files it wrote, and the verdict
        // is settled by the same path every other dispatch takes.
        await registry.observed(taken.id, exit: await guardian.endingIfAlreadyOver()
            ?? .unreported)
    }
}
