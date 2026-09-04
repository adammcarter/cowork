import Darwin
import Foundation

/// Watches the workers that outlived the cowork which started them, and settles
/// their records through the ordinary path.
///
/// **It exists because a detached worker has no exit notice to subscribe to.**
/// `kqueue`'s process filter and every other arrival mechanism in this codebase
/// watch a CHILD; an adopted worker is somebody else's child — its parent is
/// gone, so the kernel has reparented it — and the only thing left to ask is
/// whether the process is still there. So this polls, and it polls through
/// `identity(of:)` rather than `kill(pid, 0)`, which is the codebase's own
/// liveness contract and the reason a corpse is not mistaken for a worker.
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
                credentials: (any Credentials)? = nil,
                beat: Duration = DetachedObserver.beat) {
        self.registry = registry
        self.records = records
        self.control = control
        self.events = events
        self.discovery = discovery
        self.root = root
        self.credentials = credentials
        self.beat = beat
    }

    /// Where the credential a record NAMES is resolved, so what this cowork
    /// seals is redacted the way the launching cowork would have redacted it.
    /// `nil` resolves nothing, and a record that names no credential asks for
    /// nothing.
    private let credentials: (any Credentials)?

    /// What to strike from an adopted run's transcript: the value the record's
    /// credential reference resolves to HERE, through this cowork's own file
    /// and environment. A reference that no longer resolves — the name has
    /// gone from the file — redacts nothing, because there is no value to
    /// strike and inventing one would be worse than none.
    ///
    /// A credential file that FAULTS here — untrusted, oversized, malformed —
    /// is treated the same way, and that is a decision rather than the collapse
    /// ADR 032 clause 14 forbids: the alternative is to refuse to seal a run
    /// that has already ended, leaving its transcript unservable over a file
    /// that was fine at dispatch and is broken now. The fault is still reported
    /// by name on the next dispatch that needs the file; it does not hide here.
    private func redaction(for taken: Ownership.Adoptable) -> CredentialRedaction {
        guard let credentials,
              let spelled = taken.credentialReference,
              let reference = CredentialReference(configValue: spelled)
        else { return .none }
        return .resolved(try? credentials.value(of: reference))
    }

    /// Settle everything that can be settled NOW, and hand back what still has
    /// to be watched.
    ///
    /// **Two cases end here rather than in a background task, and both for one
    /// reason: what this does has already happened by the time the process can
    /// exit.** A cowork that answers one question and leaves does not outlive
    /// its own detached tasks — measured, a record settled `timed_out` inside
    /// one nobody waited for, and the worker it claimed to have stopped went on
    /// running.
    ///
    /// ```
    ///   the worker has ENDED     everything is on the disk already: the
    ///                            transcript in its files, the ending in the one
    ///                            its wrapper wrote. Nothing to wait for, so it
    ///                            settles beside the owner-loss sweep.
    ///   it is PAST ITS BOUND     the ending is claimed and the worker stopped,
    ///                            here, because a worker cowork has said it
    ///                            stopped is one cowork stops.
    /// ```
    ///
    /// A worker still inside its bound and still going is the opposite case and
    /// gets the opposite treatment: it may have hours left, and nothing about
    /// serving the first tool should wait for it.
    public func settlingWhatIsOver(_ adoptable: [Ownership.Adoptable]) async
        -> [Ownership.Adoptable] {
        var running: [Ownership.Adoptable] = []
        let now = Int(Date().timeIntervalSince1970)
        for taken in adoptable {
            if taken.worker.isPast(deadline: taken.deadline, at: now) {
                guard let guardian = await adopting(taken) else { continue }
                await registry.holdAdopted(guardian, for: taken.id)
                await registry.overranWhileNobodyWatched(taken.id)
                continue
            }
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

    /// Take the live slot for every worker still running, BEFORE anybody starts
    /// watching them.
    ///
    /// **The window this closes is small and real.** The slot is what the drain
    /// counts, and taking it inside the watch task leaves an interval — from the
    /// registry being attached to the task first running — in which an adopted
    /// worker is running and `liveDispatches` reads zero. A retire decided in
    /// that interval finds nothing live and the daemon exits under the worker.
    /// Measured with a bounded wait in the test: the count really does start at
    /// zero and climb.
    ///
    /// So the slots are taken synchronously, on the caller's turn, and the watch
    /// that follows only observes what is already held.
    public func holding(_ adoptable: [Ownership.Adoptable]) async -> [Ownership.Adoptable] {
        var held: [Ownership.Adoptable] = []
        for taken in adoptable {
            guard let guardian = await adopting(taken) else { continue }
            await registry.holdAdopted(guardian, for: taken.id)
            held.append(taken)
        }
        return held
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

    /// A guardian holding this adopted worker, or `nil` when the record cannot
    /// be read or the adoption is refused.
    ///
    /// Factored out because BOTH paths need one and neither may build its own: a
    /// run already past its bound is stopped in the startup and one still going
    /// is watched afterwards, and a second construction would be a second place
    /// the row's frozen rules could be read differently.
    private func adopting(_ taken: Ownership.Adoptable) async -> Guardian? {
        guard let record = try? records.record(taken.id) else { return nil }
        let sinks = DetachedSinks.of(taken.id, under: root, task: false)
        let guardian = Guardian(
            // The invocation is not used — nothing is spawned — but a guardian
            // is built around one, and this names nothing rather than inventing
            // a command that was never run.
            invocation: Invocation(executable: "/nonexistent", arguments: []),
            workspace: nil,
            // NO bound here, and the absence is deliberate. The ceiling this run
            // is under was anchored at a spawn in a process that has died, and a
            // fresh `ExecutionBound` would start counting again from now —
            // granting the worker a whole new ceiling, which is the exact defect
            // measuring from the spawn exists to prevent. Whether it has already
            // passed is asked of the wall clock instead.
            bound: .unbounded,
            mark: taken.id,
            // THE WORKER'S OWN STATEMENT, reopened from where it was written. A
            // worker that declares it is BLOCKED and then exits zero is
            // `blocked`, not `succeeded` — absent a declaration a clean exit is
            // a success, so an adopter passing no channel here would publish
            // one, and the caller would never learn the work stopped for want of
            // a grant.
            //
            // It is readable at all only because a detached run's channel lives
            // under the records store rather than in a temporary directory named
            // after a pid that no longer exists, and because the secret it is
            // sealed with was written into the record. `nil` for a record
            // carrying no token, which is every run whose channel could not be
            // made.
            channel: taken.declarationToken.map {
                DeclarationChannel(directory: DetachedSinks.directory(of: taken.id, under: root)
                    .appendingPathComponent("declare"), token: $0,
                    // AND ITS JOURNAL, which is not under `detached/` and never
                    // was. A worker adopted after its launching cowork died is
                    // still a worker somebody may have to answer, so the
                    // adopter has to hold the same journal the dispatcher gave
                    // it — reconstructed from the root and the identifier,
                    // which is all `of(_:under:)` has ever needed.
                    journal: WorkerJournal.of(taken.id, under: root))
            },
            control: control, events: events(),
            discovery: discovery,
            // The row's rules, off the RECORD. What admitted this launch is what
            // judges its ending — this process's configuration may have moved
            // since, or may not hold the row at all. A record that names none is
            // judged by its exit code, which is what it ran under.
            verdictRule: record.verdictRule ?? .exitCode,
            outputKind: record.outputKind ?? .raw,
            // And the credential it ran with, resolved afresh: the sealed
            // transcript is produced HERE, so the redactor has to be here too.
            redacting: redaction(for: taken),
            detached: sinks)
        do {
            try await guardian.adopt(taken.worker, deadline: taken.deadline)
        } catch {
            return nil
        }
        return guardian
    }

    /// One adopted record, watched to its ending and settled.
    public func observe(_ taken: Ownership.Adoptable) async {
        guard let guardian = await adopting(taken) else { return }
        // Held again rather than assumed: `settlingWhatIsOver` reaches this for
        // a worker that has already ended without going through `holding`, and
        // holding one twice is an idempotent write of the same two facts.
        await registry.holdAdopted(guardian, for: taken.id)
        // AND THE WATCH FOR A QUESTION, because a worker that survived the
        // death of the cowork that launched it is exactly the worker most
        // likely to be waiting on somebody. The journal is reconstructed from
        // the root and the identifier, so this process can read and answer one
        // without holding anything the dead process held.
        //
        // UNBOUNDED, on the same argument this file already makes about the
        // ceiling: the row's input bound was anchored at a launch in a process
        // that has gone, and a fresh one started here would be a limit nobody
        // set beginning again from now.
        await registry.beginWatchingForQuestions(of: taken.id)

        while await guardian.adoptedWorkerIsStillThere() {
            try? await Task.sleep(for: beat)
            // The ceiling is re-asked on every pass, so a worker that runs past
            // it while THIS cowork is watching is stopped by this cowork rather
            // than left until some later one adopts it again.
            if await guardian.adoptedRunIsPastItsBound() {
                await registry.overranWhileNobodyWatched(taken.id)
                return
            }
        }

        // The worker is gone. What it ended as is read off the file its own
        // wrapper wrote, its transcript off the files it wrote, and the verdict
        // is settled by the same path every other dispatch takes.
        await registry.observed(taken.id,
                                exit: await guardian.endingIfAlreadyOver() ?? .unreported)
    }
}
