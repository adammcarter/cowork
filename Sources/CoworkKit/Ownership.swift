import Foundation

/// Which run of which process wrote a record.
///
/// A name, and only a name. It says who was there; it never says they have gone.
/// Reconciling on that evidence alone is how a starting process settles another
/// live server's `running` dispatches, and how a foreign process wins a
/// cancellation it holds no guardian to carry out (ADR 018 clause 15).
public struct Epoch: Equatable, Sendable, Codable {
    public let value: String

    /// Internal for the same reason `DispatchID`'s is: an epoch is minted by
    /// cowork and handed back, never invented from outside. This one rebuilds
    /// an epoch that was already written down.
    init(value: String) {
        self.value = value
    }

    /// A fresh epoch for this run of this process.
    ///
    /// Never derived from the process identifier, which the system reuses. Two
    /// cowork runs that agreed on an epoch would agree on a lease, and the live
    /// one's records would look reconcilable to the other — which is the exact
    /// takeover the lease exists to refuse.
    public static func minted() -> Epoch {
        Epoch(value: "e_" + UUID().uuidString)
    }
}

/// The caller asked to decide the ending of a record another process is still
/// holding, under the name reconciliation reaches it by.
///
/// Refused by name rather than silently ignored: a process that asked to settle
/// somebody else's dispatch is entitled to know that nothing happened and whose
/// record it was (ADR 018 clause 15).
///
/// One type and not two. Reconciliation and the ordinary settle path refuse
/// this identically, and a second enum saying the same thing would let a caller
/// catch one spelling and be surprised by the other — which is how the settle
/// path came to report a refusal as a fault.
public typealias RecordOwnershipRefusal = DispatchRecordRefusal

/// This process's claim to the records it writes.
///
/// Ownership is a LEASE, not a stamp. The process takes an exclusive advisory
/// lock on its own epoch at construction and holds it until it exits, and every
/// live record carries the epoch answerable for it. Another process may settle
/// that epoch's records only after **successfully acquiring** that lock, and it
/// holds the lock through the whole reconciliation: acquisition is the liveness
/// proof. A probe that acquires and releases proves nothing, because the owner
/// may return the moment after the release.
///
/// A record whose owner is alive is read-only to everyone else. `status` reads
/// it — refusing that would make another server's work invisible rather than
/// merely unmanageable — while settling it is refused by name.
///
/// The composition root takes this process's lease before it serves a single
/// tool, and sweeps for records whose owners are gone while it holds it.
//: @use-case:dispatch.durability.a_record_whose_owner_is_alive_is_nobody_elses_to_settle
public final class Ownership: Sendable {
    /// The epoch this process holds. Every record it writes carries it, and no
    /// other process may settle those records while this one is alive.
    public let epoch: Epoch

    /// Held for the whole life of this object, which is the whole life of the
    /// process. Letting it go early would advertise this process as gone while
    /// its workers are still running.
    private let lease: RecordLock.Held

    /// The eyes the reused-pid guard looks through. `RealProcessDiscovery` for
    /// a real server; injectable so a test can spoof a number's new owner, which
    /// is the one hazard that cannot be staged any other way — waiting for the
    /// kernel to recycle a pid is not a test.
    private let discovery: any ProcessDiscovery
    /// What stops a worker the sweep finds still running under a dead owner.
    /// Injected for the reason `discovery` is: a test plants a pid it controls
    /// and reads which signals arrived, without a real worker to kill.
    private let control: any ProcessControl

    /// Take this process's lease and keep it.
    ///
    /// `root` is the record root the store writes to; the lease sits beside the
    /// dispatch directories under it. Construction fails rather than proceeds
    /// unleased: a process that wrote records under an epoch it does not hold
    /// would advertise every one of them as reconcilable by anybody.
    public init(root: URL, epoch: Epoch,
                discovery: any ProcessDiscovery = RealProcessDiscovery(),
                control: any ProcessControl = RealProcessControl()) throws {
        self.discovery = discovery
        self.control = control
        guard EpochLease.isNameable(epoch) else {
            throw DispatchRecordFault.cannotWrite(
                "epoch \(epoch.value) cannot name a lease file")
        }
        self.epoch = epoch
        let file = EpochLease.file(root: root, epoch: epoch)
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw DispatchRecordFault.cannotWrite("opening \(file.path) to lease: \(error)")
        }
        // Non-blocking, and a refusal here is a fault rather than something to
        // wait out. Epochs are minted unique, so a held one means two processes
        // believe they are the same run — and waiting for the other to finish
        // would let the second one write records under a lease it never had.
        guard let lease = try RecordLock(leasing: file).seized() else {
            throw DispatchRecordFault.cannotWrite(
                "epoch \(epoch.value) is already held by a live process")
        }
        self.lease = lease
    }

    /// Settle a record whose owner is proven gone.
    ///
    /// Throws `ownedElsewhere` when the owner's lease cannot be taken, and in
    /// that case nothing on disk is read for authority, written, or touched.
    ///
    /// A record this process already owns is left alone: this process is alive,
    /// so nothing about it was lost. So is a record carrying no owner at all —
    /// one written before leases existed. Inventing an owner for it would let a
    /// new build settle the live work of an old one that is still running.
    public func reconcile(_ id: DispatchID, in store: FileSystemDispatchRecords) throws {
        guard let snapshot = try store.record(id) else {
            throw DispatchRecordRefusal.noSuchRecord(id)
        }
        // The snapshot decides only WHOSE lease to reach for. Everything it says
        // about the record's state is re-read under the dispatch lock, because a
        // read that took no lock is not authority (ADR 018 clause 15).
        guard let owner = snapshot.owner, owner != epoch else { return }
        try holdingLease(of: owner, reconciling: id, in: store) {
            try self.settleOwnerLoss(id, ownedBy: owner, in: store)
        }
    }

    /// Bounded sweep over every record this process could take responsibility
    /// for.
    ///
    /// Bounded means one pass: each record is read once and each dead owner's
    /// lease is attempted once. There is no retry and no recursion, so a sweep
    /// cannot become the thing that stops cowork serving.
    ///
    /// It covers live records AND terminal records whose settlement is still
    /// `pending`. The second is the case a live-records-only sweep misses
    /// forever: the ending won, then the owner died before the transcript, the
    /// EOF state and the containment result could be written, so `wait` hangs on
    /// a settlement that is never coming (ADR 018 clause 17).
    ///
    /// An owner still holding its lease is skipped rather than reported. A sweep
    /// asks which records are unclaimed; a live owner is the ordinary answer.
    public func sweep(_ store: FileSystemDispatchRecords) throws {
        _ = try sweeping(store)
    }

    /// One record whose worker outlived the process that started it, handed to
    /// whoever will observe it now.
    ///
    /// The sweep hands these BACK rather than acting on them, and the split is
    /// the design: settling a record is a store operation this type performs
    /// under a lease, and observing a live process for minutes or hours is not.
    /// A sweep that waited on a worker would be the thing that stops cowork
    /// serving — which is exactly what "bounded means one pass" exists to
    /// prevent.
    public struct Adoptable: Equatable, Sendable {
        public let id: DispatchID
        public let worker: RecordedWorker
        /// The absolute second its ceiling passes, from the record. A bound set
        /// by a process that has since died is still the bound.
        public let deadline: Int?
        /// The secret this run's declaration channel is sealed with, so an
        /// adopter can read what the worker said about its own ending rather
        /// than judging it by an exit code.
        public let declarationToken: String?
        /// The name of the credential the run was launched with, `env:NAME`,
        /// for the adopter to resolve and redact with. Never the value.
        public let credentialReference: String?

        public init(id: DispatchID, worker: RecordedWorker, deadline: Int?,
                    declarationToken: String?, credentialReference: String? = nil) {
            self.id = id
            self.worker = worker
            self.deadline = deadline
            self.declarationToken = declarationToken
            self.credentialReference = credentialReference
        }
    }

    /// The sweep, and the detached records it did NOT settle.
    ///
    /// **A detached worker is not owner loss, and settling it as such is the
    /// whole defect this diverts around.** The owner is genuinely gone, so every
    /// signal `settleOwnerLoss` reads is true — and its conclusion is false: no
    /// worker outcome was lost, because the worker is still there, still
    /// writing into the records store, and its transcript and its ending are on
    /// the disk waiting for somebody to read them. A record cancelled here
    /// would be a finished piece of work reported as abandoned.
    ///
    /// Diverting is not the same as claiming. What comes back is a record this
    /// process has TAKEN OWNERSHIP OF — the owner is rewritten to this epoch
    /// under the dead owner's lease, in the same indivisible step — which is
    /// what makes adoption exclusive on a machine running several coworks over
    /// one records root. Without the rewrite, two servers starting at once
    /// would both find the same unclaimed record and both go to settle it.
    public func sweeping(_ store: FileSystemDispatchRecords) throws -> [Adoptable] {
        var adoptable: [Adoptable] = []
        var lost: [(owner: Epoch, records: [DispatchID])] = []
        for id in try store.identifiers() {
            // A record this store cannot read is not one this process can take
            // responsibility for, so it is passed over rather than thrown. One
            // damaged record must not stop the sweep settling every other dead
            // owner's work — and the record itself still reports its fault to
            // anyone who reads it directly.
            guard let record = try? store.record(id), let owner = record.owner,
                  owner != epoch, isUnfinished(record) else { continue }
            if let existing = lost.firstIndex(where: { $0.owner == owner }) {
                lost[existing].records.append(id)
            } else {
                lost.append((owner, [id]))
            }
        }
        for (owner, records) in lost {
            // One acquisition for the whole epoch rather than one per record.
            // The lease is the liveness proof, and letting it go between records
            // would open a window in which the next acquisition is refused —
            // leaving one owner's work half settled for no reason anybody could
            // read off the records.
            _ = try RecordLock(leasing: store.leaseFile(of: owner)).withExclusionIfFree {
                store.note(.lease(owner))
                for id in records {
                    // The divert, INSIDE the dead owner's lease. Both halves of
                    // it — deciding this record is adoptable and taking it — are
                    // one indivisible step for the reason the settle beside it
                    // is: two coworks starting at once must not both find the
                    // same unclaimed record.
                    if let taken = try adopting(id, ownedBy: owner, in: store) {
                        adoptable.append(taken)
                        continue
                    }
                    // AN ATTACHED WORKER THAT OUTLIVED ITS OWNER IS STOPPED,
                    // not merely written off. The record is settled `cancelled`
                    // as owner loss, which is the truth about the RECORD — and
                    // it used to be the whole of what happened, on the belief
                    // that an attached worker dies with its parent. It does not:
                    // measured 2026-09-03, three cursor workers spawned by a
                    // cowork that was replaced at 22:39 were still running at
                    // 22:54, reparented to launchd, committing to their branches,
                    // while their records said `cancelled` and `dispatch_list
                    // running` returned nothing. A record that says cancelled
                    // beside a worker that is still working is the one state
                    // "running" exists to make impossible.
                    //
                    // So the worker the record names is stopped, under the same
                    // reused-pid guard adoption applies: a pid whose start time
                    // no longer matches belongs to a stranger and is not
                    // signalled on the strength of the number.
                    stopOrphan(of: id, in: store)
                    try settleOwnerLoss(id, ownedBy: owner, in: store)
                }
            }
        }
        return adoptable
    }

    /// Stop the attached worker a dead owner's record still names, if it is
    /// still the same process.
    ///
    /// SIGTERM to the GROUP, as `dispatch_cancel` sends, so a worker's own
    /// children go with it; the grace-then-SIGKILL that cancel applies is not
    /// applied here, because nothing is left to observe the grace — the process
    /// that would have waited is the one that died. A worker that ignores
    /// SIGTERM is the accepted residue, and it is a smaller one than every
    /// worker of every replaced cowork running for ever.
    private func stopOrphan(of id: DispatchID, in store: FileSystemDispatchRecords) {
        guard let record = try? store.record(id),
              record.attachment == .attached, !record.state.isTerminal,
              let worker = record.worker,
              let identity = discovery.identity(of: worker.pid),
              worker.isStill(identity) else { return }
        _ = control.signalGroup(worker.group, SIGTERM)
    }

    /// Take a detached record over instead of settling it, or answer `nil` for
    /// every record this does not apply to.
    ///
    /// `nil` — and therefore the ordinary owner-loss settlement — for four
    /// different records, and each of them is a decision rather than a gap:
    ///
    /// ```
    ///   an ATTACHED record          its worker died with its parent, exactly as
    ///                               it always has. Nothing to adopt, and the
    ///                               durability rules settle it unchanged.
    ///   a TERMINAL record           the run is over; what is missing is its
    ///                               evidence, which is `settleOwnerLoss`'s job
    ///   a record naming NO WORKER   half a pair is not an identity and there is
    ///                               no pair at all here. Nothing may be adopted
    ///                               on a record that cannot say what to adopt.
    ///   a REUSED pid                the number now belongs to a different
    ///                               process — its start time says so — and
    ///                               adopting it would be taking a stranger for
    ///                               this dispatch's worker. Settled as owner
    ///                               loss, which is the truth: the worker cannot
    ///                               be found.
    /// ```
    private func adopting(_ id: DispatchID, ownedBy owner: Epoch,
                          in store: FileSystemDispatchRecords) throws -> Adoptable? {
        guard let record = try? store.record(id),
              record.attachment == .detached, !record.state.isTerminal,
              let worker = record.worker else { return nil }
        // THE REUSED-PID GUARD, and it is asked before anything is claimed. A
        // process that is gone leaves no identity, and one whose start time
        // differs is a stranger wearing a freed number; neither is this
        // dispatch's worker, and neither may be signalled, waited on, or
        // adopted on the strength of the number.
        //
        // A worker that has ALREADY FINISHED is also gone by this test, and that
        // is deliberate: its transcript and its ending are on the disk, so it is
        // adopted anyway and settled from them. What must never be adopted is a
        // record whose pid belongs to somebody else.
        if let identity = discovery.identity(of: worker.pid), !worker.isStill(identity) {
            return nil
        }
        // TAKEN, under the dead owner's lease, before this returns. From here
        // the record carries THIS process's epoch, which this process holds for
        // its whole life — so no other cowork will find it unclaimed, and the
        // ordinary owner-loss rules cover it again the moment this one dies.
        _ = try? store.noteWorker(id, worker, deadline: record.deadline,
                                  declarationToken: record.declarationToken, owner: epoch)
        return Adoptable(id: id, worker: worker, deadline: record.deadline,
                         declarationToken: record.declarationToken,
                         credentialReference: record.credentialReference)
    }

    /// Take away every standing carrier whose dispatch nobody is answerable for
    /// any more.
    ///
    /// **A carrier that outlives its dispatch is never launched through.**
    /// Cowork can be SIGKILLed between writing the file and settling, and the
    /// residue is worse than ordinary litter: an agent whose seeded
    /// configuration reads a fixed path would silently inherit a dead
    /// dispatch's rules as its own. So the claim is durable, and this is what
    /// reconciles it — before a single tool is served, and before any launch.
    ///
    /// **And a carrier belonging to a LIVE dispatch survives.** A sweep that
    /// removed every carrier it found would satisfy every "the orphan is gone"
    /// assertion perfectly and pull the rules out from under a worker that is
    /// still running on another station. So the gate is the same liveness proof
    /// reconciliation uses everywhere else: the owner's lease coming free, held
    /// across the removal. An owner still holding it is skipped, not reported —
    /// a live owner is the ordinary answer.
    ///
    /// Bounded, like `sweep`: one pass, one lease attempt per owner, no retry.
    /// It never throws — a carrier this process could not reach is litter, and
    /// litter is not a reason to refuse to serve.
    public func sweepStandingCarriers(_ store: FileSystemDispatchRecords) {
        // Grouped by owner in a list rather than a dictionary, exactly as
        // `sweep` groups: an epoch is a NAME with an identity, and giving it a
        // hash for the convenience of one loop is a wider promise than this
        // needs.
        var lost: [(owner: Epoch, carriers: [(id: DispatchID, claim: StandingEvidence.Claim)])] = []
        for id in (try? store.identifiers()) ?? [] {
            // A record this store cannot read is not one this process can take
            // responsibility for, and a record with no durable claim names no
            // file this process may remove. Both are passed over rather than
            // guessed at: unlinking on a guess is unlinking a stranger's file.
            guard let record = try? store.record(id), let claim = record.standing?.claim
            else { continue }
            // An unowned record is one written before leases existed, so there
            // is no lease to prove anything with and nothing may be removed on
            // its behalf. A record this process owns cannot exist at startup —
            // the epoch was minted a moment ago.
            guard let owner = record.owner, owner != epoch else { continue }
            if let existing = lost.firstIndex(where: { $0.owner == owner }) {
                lost[existing].carriers.append((id, claim))
            } else {
                lost.append((owner, [(id, claim)]))
            }
        }
        for (owner, carriers) in lost {
            _ = try? RecordLock(leasing: store.leaseFile(of: owner)).withExclusionIfFree {
                for carrier in carriers {
                    reclaim(carrier.claim, of: carrier.id, in: store)
                }
            }
        }
    }

    // MARK: -

    /// Take one dead dispatch's carrier away, and write down what that came to
    /// where nobody has written anything yet.
    ///
    /// The outcome is recorded only for a record that carries none. A station
    /// that observed `failed` and then died observed it truthfully, and
    /// overwriting that with what a later process managed would erase the
    /// evidence of a cleanup that really did fail.
    private func reclaim(_ claim: StandingEvidence.Claim, of id: DispatchID,
                         in store: FileSystemDispatchRecords) {
        let outcome = StandingCarrier.reclaiming(claim)
        guard let record = try? store.record(id), let standing = record.standing,
              standing.cleanup == nil else { return }
        _ = try? store.noteStanding(id, standing.cleanedUp(outcome), owner: nil)
    }

    /// Whether a lost owner left anything undone here: a live record to end, or
    /// a terminal one whose evidence never arrived.
    private func isUnfinished(_ record: DispatchRecord) -> Bool {
        record.state.isTerminal ? record.settlement == .pending : true
    }

    /// Run `body` with the owner's lease taken and still held.
    ///
    /// The lease FIRST and the per-dispatch lock second, never reversed. The
    /// reverse deadlocks: this process would hold the dispatch lock waiting for
    /// the owner's lease while the owner holds its lease waiting for the
    /// dispatch lock (ADR 018 clause 15).
    private func holdingLease<T>(of owner: Epoch, reconciling id: DispatchID,
                                 in store: FileSystemDispatchRecords,
                                 _ body: () throws -> T) throws -> T {
        let outcome = try RecordLock(leasing: store.leaseFile(of: owner)).withExclusionIfFree {
            store.note(.lease(owner))
            return try body()
        }
        guard let outcome else { throw RecordOwnershipRefusal.ownedElsewhere(id, by: owner) }
        return outcome
    }

    /// Write what owner loss means for this record, under its lock, from what
    /// the record says there and then.
    ///
    /// Called only with the owner's lease already held.
    private func settleOwnerLoss(_ id: DispatchID, ownedBy owner: Epoch,
                                 in store: FileSystemDispatchRecords) throws {
        _ = try store.reconciling(id, ownedBy: owner) { current in
            guard current.state.isTerminal else {
                // `cancelled`, never `failed`. `failed` describes what a worker
                // or a launch did, and owner loss is an orchestrator event — no
                // worker outcome was observed at all, and for a record caught
                // mid-launch cowork does not even know whether a spawn happened
                // (ADR 018 clause 16).
                guard current.state.canEnd(as: .cancelled) else { return nil }
                // A transfer still in flight becomes `uncertain`, and `settled`
                // now does that for EVERY ending rather than for this one
                // alone. The process that would have settled it is gone here,
                // and gone by containment everywhere else — one fact, so one
                // place that acts on it.
                return current.settled(as: Self.ownerLost(owner), with: nil)
                    .settling(nil, containment: .unchecked, sawEOF: .unknown)
                    .capturing(Self.captureLostWith(current.capture))
            }
            // The ending that won is not revisited. Only its evidence is
            // settled, so a waiter resumes instead of hanging on an owner that
            // will never come back to finish the job (ADR 018 clause 5).
            guard current.settlement == .pending else { return nil }
            // The output that is already there, not `nil`. Evidence explains an
            // ending; erasing what the worker managed to say would be this
            // reconciliation destroying the very thing it exists to preserve.
            return current.settling(current.output, containment: .unchecked, sawEOF: .unknown)
                .capturing(Self.captureLostWith(current.capture))
        }
    }

    /// What owner loss means for the bytes the lost process was holding.
    ///
    /// During execution the retained tail lives ONLY in memory, so a cowork
    /// that dies before it seals loses it — that is the accepted price of not
    /// spilling periodically. What is not acceptable is the answer that costs
    /// nothing to give and is a lie:
    ///
    /// ```
    ///   the worker said nothing      an answer a caller acts on
    ///   nobody kept what it said     a completely different one
    /// ```
    ///
    /// So an armed capture becomes UNAVAILABLE from the start of the channel,
    /// and never empty and never complete. There is no honest coordinate left
    /// to name — the ring, the count and the position went with the process —
    /// so none is invented.
    ///
    /// A generation that was already sealed crosses untouched: the bytes
    /// reached the disk before the owner went, and they are still there.
    private static func captureLostWith(_ capture: CaptureState?) -> CaptureState {
        switch capture {
        case .active, .none: .unavailable(reason: "owner_lost_before_seal")
        case let .some(settled): settled
        }
    }

    /// What cowork says about a dispatch whose owner disappeared.
    ///
    /// `exitCodeOnly` because the alternative would be worse: `declared` claims
    /// the worker said how it went, and nothing was heard from it at all. The
    /// diagnostics carry the provenance — which epoch was lost — so the record
    /// says what happened to it rather than implying somebody watched it end.
    private static func ownerLost(_ owner: Epoch) -> Verdict {
        Verdict(state: .cancelled, diagnostics: ["owner-lost", "epoch=\(owner.value)"],
                strength: .exitCodeOnly,
                // The station's loss, and it says so rather than borrowing the
                // transfer's cause. A record left `running` with its owner gone
                // is work no later reader can account for; one that named an
                // input-delivery fault would blame a channel that may have been
                // perfectly fine.
                cause: .cancelled(.ownerLoss))
    }
}
//: @use-case:end dispatch.durability.a_record_whose_owner_is_alive_is_nobody_elses_to_settle

/// Where an epoch's lease lives.
///
/// One spelling, used by the store and by `Ownership` alike. A process taking
/// its lease at one path while another looks for it at a slightly different one
/// would be two processes excluding nobody.
enum EpochLease {
    /// Beside the dispatch directories rather than inside one: a lease belongs
    /// to a process and outlives every individual record it wrote. Identifiers
    /// are minted with a `d_` prefix, so this name can never collide with one.
    static let directory = ".epochs"

    static func file(root: URL, epoch: Epoch) -> URL {
        root.appendingPathComponent(directory)
            .appendingPathComponent("\(epoch.value).lease")
    }

    /// Whether this epoch can name a file and nothing else.
    ///
    /// Checked rather than trusted. An epoch carrying a separator would put its
    /// lease somewhere other than `.epochs`, and two processes whose leases land
    /// in different directories exclude nobody.
    static func isNameable(_ epoch: Epoch) -> Bool {
        !epoch.value.isEmpty && epoch.value != "." && epoch.value != ".."
            && !epoch.value.contains("/") && !epoch.value.contains("\0")
    }
}
