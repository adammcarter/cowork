import CoworkKit
import CoworkWire
import Foundation

/// What one cowork PROCESS holds for its whole life, whoever it is serving.
///
/// The split between this and `Station` is the daemon's whole shape. A ground is
/// the records root and everything whose identity is the process: the store, the
/// ownership lease, the workspace root, the teardown runner. A station is one
/// CONNECTION — one session's configuration snapshot, its identity, its live
/// dispatches — and a daemon holds one ground and as many stations as there are
/// sessions attached to it.
///
/// Nothing here is per-session, and that is checked by construction rather than
/// by care: a value that varied per session and lived here would be one session
/// reading another's, which is the defect the daemon exists to make impossible.
struct Ground: Sendable {
    /// Where the configuration file is. Read again for every station rather
    /// than held as text, because one daemon outlives many edits of it.
    let configurationPath: String
    let recordsPath: String
    let records: FileSystemDispatchRecords
    let ownership: Ownership
    let workspaceRoot: WorkspaceRoot
    let teardownRunner: TeardownRunner
    /// WHERE AN ADOPTED WORKER IS HELD, and it is the ground's rather than any
    /// station's.
    ///
    /// **A session's registry is the wrong home, and `Registry.shutdown` is
    /// why.** A session hanging up ends every dispatch its registry holds —
    /// which is exactly right for the workers that session started, and exactly
    /// wrong for one it merely adopted: the whole point of a detached worker is
    /// that it outlives the session, and a build that adopted it into a station
    /// would kill it the moment that session left. It would have survived its
    /// first cowork's death only to be killed by its second.
    ///
    /// So adopted runs go in a registry ONE PER DAEMON, alongside the lease and
    /// the store — the other things whose identity is the process rather than
    /// the session. It is attached to the drain like any other, so a daemon
    /// cannot retire under a worker it adopted.
    ///
    /// The ceiling and the age come from no session's snapshot, because an
    /// adopted run belongs to no session: the standing budget is what a machine
    /// that made no choice runs under, and seals here are for work whose own
    /// configuration may not even be loadable any more.
    let adopted: Registry
    /// The records root as a URL, for the sweeps that walk it.
    var expiryRoot: URL { URL(fileURLWithPath: recordsPath) }

    /// A start-up refusal, with the exit status an operator acts on.
    ///
    /// A THROWN value rather than a call to `exit`, because the same startup now
    /// runs in two places: a process that IS the server, which exits, and a
    /// daemon accepting a connection, which must say so on that connection and
    /// keep serving the others. A refusal that terminated the process would take
    /// every other session down with it.
    struct Refused: Error, CustomStringConvertible, Sendable {
        let message: String
        /// `EX_CONFIG`, `EX_NOPERM` or `EX_CANTCREAT`, unchanged from the
        /// statuses a direct stdio cowork has always exited with.
        let status: Int32
        var description: String { message }
    }

    /// The paths a process serves from, out of its own environment.
    static func paths(in environment: [String: String]) -> (configuration: String, records: String) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return (environment["COWORK_CONFIG"]
                    ?? home.appendingPathComponent(".cowork/config.toml").path,
                environment["COWORK_RECORDS"]
                    ?? home.appendingPathComponent(".cowork/dispatches").path)
    }

    /// Establish the store, the trust boundary and the lease — everything a
    /// process must hold before it may serve anybody.
    init(configurationPath: String, recordsPath: String) throws(Refused) {
        self.configurationPath = configurationPath
        self.recordsPath = recordsPath

        /// The trust boundary, checked before the store so much as touches the
        /// root. One records root is one trust domain — `list` enumerates every
        /// task, path and outcome under it — so a root owned by another account,
        /// or one whose final path component is a symlink, is refused BY NAME
        /// before any tool is served. Its own exit status, because an operator
        /// acts differently on the two answers: 73 means "cowork could not make
        /// the store", 77 means "this root is not cowork's to serve".
        do {
            try RecordsRootTrust.establish(at: recordsPath)
        } catch {
            throw Refused(message: "cowork: \(recordsPath): \(error)", status: 77)
        }

        /// The store is created before any tool is served too. A records
        /// directory cowork cannot make is a dispatch it could never write down,
        /// and finding that out on the first call would mean accepting work it
        /// cannot record.
        do {
            records = try FileSystemDispatchRecords(root: URL(fileURLWithPath: recordsPath))
        } catch {
            throw Refused(message: "cowork: \(recordsPath): \(error)", status: 73)
        }

        /// This process's lease, taken before anything else and held until it
        /// exits. Constructing it IS taking the lease: a process that wrote
        /// records under an epoch it does not hold would advertise every one of
        /// them as reconcilable by anybody (ADR 018 clause 15).
        ///
        /// ONE lease for the daemon rather than one per connection, and that is
        /// honest rather than a compromise: the workers really are this
        /// process's children, and they really do all die with it. Which SESSION
        /// started a dispatch is carried by its lineage and never by the epoch —
        /// `dispatch_list scope: session` filters on `record.lineage.root`.
        do {
            ownership = try Ownership(root: URL(fileURLWithPath: recordsPath), epoch: .minted())
        } catch {
            throw Refused(message: "cowork: \(recordsPath): \(error)", status: 73)
        }

        /// Cowork-owned per-dispatch directories share the records root's trust
        /// domain. A provisioned workspace selection chooses one of these
        /// locations; it does not add a sandbox around the worker that starts
        /// there.
        do {
            workspaceRoot = try WorkspaceRoot(
                at: URL(fileURLWithPath: recordsPath)
                    .appendingPathComponent("workspaces", isDirectory: true))
        } catch {
            throw Refused(message: "cowork: \(recordsPath)/workspaces: \(error)", status: 73)
        }

        /// What runs a settled dispatch's declared teardown (ADR 027), and the
        /// records-driven startup pass beside it. ONE runner, built here at the
        /// composition root: the real process seam, the real workspace root, and
        /// the default deadline — never the injectable one.
        teardownRunner = TeardownRunner(control: RealProcessControl(), root: workspaceRoot)

        /// Under the DAEMON'S OWN lease, exactly as a station's registry is: an
        /// adopted record was taken under this process's epoch by the sweep that
        /// found it, so the registry that settles it must write under the same
        /// one or its evidence would be refused as another owner's.
        adopted = Registry(records: records, owner: ownership.epoch,
                           outputRoot: URL(fileURLWithPath: recordsPath),
                           sealedCeiling: RetentionBudget.default.sealedBytesTotal,
                           sealedAge: RetentionBudget.default.ttlSeconds,
                           teardown: teardownRunner)
    }

    /// Reconciliation, which runs BEFORE the first tool is served and which
    /// serving waits for.
    ///
    /// A dispatch admitted while a dead owner's records were still unswept could
    /// be answered from a store that is about to change underneath it — and a
    /// caller reading `running` for work whose owner died would be reading a
    /// claim nobody is behind.
    ///
    /// ONCE PER PROCESS, never per connection. Every one of these passes
    /// reconciles what a PREVIOUS run left, and a pass running beside dispatches
    /// another connection is accepting can read a record caught mid-launch as
    /// one whose worker never existed — reclaiming the tree under a live worker.
    /// The hazard is named at `sweepNeverSpawned` itself; running these before
    /// the first connection is admitted removes the class structurally.
    ///
    /// It hands back the detached workers this process has TAKEN OVER but not
    /// yet settled — the ones still running. See `adopt(_:)`, which is what the
    /// caller does with them.
    @discardableResult
    func reconcile() throws(Refused) -> [Ownership.Adoptable] {
        let adoptable: [Ownership.Adoptable]
        do {
            /// `sweeping` rather than `sweep`: a DETACHED record whose owner is
            /// gone is not owner loss. Every signal the owner-loss rules read is
            /// true and their conclusion is false — the worker is still there,
            /// or it finished and left its transcript and its ending on the disk
            /// — so settling it as `cancelled` would report finished work as
            /// abandoned. What comes back has been taken under this process's
            /// epoch, so no other cowork will touch it.
            adoptable = try ownership.sweeping(records)
        } catch {
            throw Refused(message: "cowork: \(recordsPath): \(error)", status: 73)
        }
        /// And every standing carrier a dead dispatch left behind. After the
        /// record sweep, deliberately: a carrier is reconcilable once nobody is
        /// answerable for its dispatch, and the sweep is what establishes that.
        /// It cannot fail the startup — a carrier this process could not reach
        /// is litter, and litter is not a reason to refuse to serve.
        ownership.sweepStandingCarriers(records)
        /// The never-spawned pass (risk R3). A crash between provisioning and
        /// the spawn strands a directory at the ROOT, which the condemnation
        /// sweep never touches because no durable record authorises it to.
        _ = teardownRunner.sweepNeverSpawned(records: records)
        return adoptable
    }

    /// Take on the workers this process adopted: settle what is already over,
    /// and watch what is still running.
    ///
    /// **Settling happens HERE, in the startup, and watching happens behind
    /// it.** A worker that has ended left everything on the disk — the
    /// transcript in its files, the ending in the one its wrapper wrote — so
    /// there is nothing to wait for, and a run past its bound is stopped here
    /// for the same reason: a cowork that answers one question and leaves does
    /// not outlive its own detached tasks, and a worker cowork has said it
    /// stopped is one cowork stops. Measured before this was moved: a record
    /// settled `timed_out` inside a task nobody waited for, and the worker went
    /// on running.
    ///
    /// A worker still going may have hours left, so it is watched outside the
    /// handshake. `attachments` is what makes that safe to leave running: the
    /// adopted registry is attached to the drain, so a daemon cannot retire
    /// under a worker it took on. A direct stdio cowork passes none — it has no
    /// drain, and it holds the worker exactly as long as it lives, which is what
    /// a session-scoped cowork has always meant.
    func adopt(_ adoptable: [Ownership.Adoptable],
               credentials: (any Credentials)? = nil,
               attachedTo attachments: Attachments? = nil) async {
        guard !adoptable.isEmpty else { return }
        let observer = DetachedObserver(registry: adopted, records: records,
                                        control: RealProcessControl(),
                                        events: { RealProcessEventSource() },
                                        discovery: RealProcessDiscovery(),
                                        root: expiryRoot,
                                        credentials: credentials)
        let stillRunning = await observer.settlingWhatIsOver(adoptable)
        guard !stillRunning.isEmpty else { return }
        /// ATTACHED BEFORE THE WATCH STARTS, so there is no window in which the
        /// drain counts zero while an adopted worker is running. Attaching after
        /// the task began would let a retire decided in that window find nothing
        /// live and exit under it.
        await attachments?.attach(adopted)
        /// AND THE SLOTS, taken here rather than inside the task below. The slot
        /// is what the drain counts, so taking it in the task would leave an
        /// interval — attach to first run — in which an adopted worker is
        /// running and the count reads zero, and a retire decided in that
        /// interval would exit under it.
        let held = await observer.holding(stillRunning)
        /// DETACHED, so a poll loop that sleeps and wakes for hours does not
        /// inherit the executor the serve loop runs on.
        Task.detached { [adopted] in
            await observer.observe(held)
            /// The adopted work is done, so this registry stops holding the
            /// drain open. Detaching is what lets a retiring daemon finally
            /// leave; without it a daemon that adopted one worker could never
            /// exit again.
            await attachments?.detach(adopted)
        }
    }

    /// The age sweep and the condemnation sweep, run behind the handshake.
    ///
    /// Nothing in cowork wakes up on a schedule, so a machine that comes back
    /// after a fortnight off has a root full of expired transcripts and no seal
    /// coming. This is that machine's moment.
    func sweepExpired(olderThan ttlSeconds: Int) {
        SealedTranscriptAge.sweep(under: expiryRoot, olderThan: ttlSeconds)
        _ = workspaceRoot.sweep()
    }
}
