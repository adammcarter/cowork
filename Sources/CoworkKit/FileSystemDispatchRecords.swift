import Darwin
import Foundation

/// Dispatch records that outlive the process that wrote them (ADR 021).
///
/// One directory per dispatch, created exclusively, holding one record file
/// written by staging, flushing, and atomic rename. That shape is what makes
/// the promises hold together: an identifier already on disk is refused rather
/// than adopted, a reader sees a whole record or the previous one, and — the
/// part that actually earns the word durable — the drive itself has been made to
/// promise the bytes before the call returns, rather than the operating system
/// merely having accepted them into a cache the power cut will eat.
///
/// What the record cannot do is attest to its own durability. Its bytes are
/// chosen before the directory flush has been attempted, so a field inside them
/// saying `committed` lies when that flush then fails and `uncertain` lies when
/// it succeeds. Commitment is therefore attested from OUTSIDE the record, by a
/// marker written afterwards under `.committed`, and the marker's ABSENCE is
/// what means uncertain (ADR 018 clause 17).
///
/// Every mutation runs under a per-dispatch lock that holds across PROCESSES,
/// not merely across the calls this instance happens to see. Several cowork
/// servers run over one record root, and without that lock two of them read one
/// generation, both install the next, and both are told they won — which is
/// ADR 018 clause 5's exactly-one-ending rule failing at the only boundary that
/// matters (ADR 018 clause 15). Reads take nothing.
///
/// It is private to its owner: directories `0700`, records `0600`. A dispatch's
/// task is the user's and nobody else's to read.
public final class FileSystemDispatchRecords: DispatchRecords, @unchecked Sendable {
    private let root: URL
    /// What the dispatch directory's flush is allowed to do — work, refuse, or
    /// turn out to be unavailable on this filesystem. A test seam, and the only
    /// way to reach the cases the marker exists for.
    private let directoryFlush: FlushOutcome
    /// Whether mutations take the per-dispatch lock. A test seam, and `.none`
    /// is the build before this existed.
    private let locking: Locking
    /// Whether reconciliation writes down which locks it took. A test seam,
    /// off by default, and nothing in the product reads it.
    private let recordingLockOrder: Bool
    /// Records each disk barrier as it is issued. A test seam, inert when
    /// nothing is injected — production passes nothing and the three
    /// `F_FULLFSYNC` calls are unchanged. Observes rather than controls:
    /// whether a barrier runs is not this closure's to decide, and a test that
    /// could skip one would be changing durability under another name.
    private let observingBarriers: (@Sendable (Barrier) -> Void)?

    /// Where commitment is attested. It sits beside the dispatch directories
    /// rather than inside them because a reader asking "is this generation
    /// durable?" must not have to open the record to find out. Identifiers are
    /// minted with a `d_` prefix, so this name can never collide with one.
    private static let markers = ".committed"

    private let orderGate = NSLock()
    private var order: [LockTaken] = []

    public init(root: URL, flushingDirectory: FlushOutcome = .succeeding,
                locking: Locking = .advisory, recordingLockOrder: Bool = false,
                observingBarriers: (@Sendable (Barrier) -> Void)? = nil) throws {
        self.root = root
        self.directoryFlush = flushingDirectory
        self.locking = locking
        self.recordingLockOrder = recordingLockOrder
        self.observingBarriers = observingBarriers
        do {
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            // A root that already existed keeps whatever mode it had, so set it
            // rather than assume: the store is private or it is not.
            try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                  ofItemAtPath: root.path)
            // Eagerly, unlike `.committed`, which is made when the first marker
            // needs it. A foreign process may take its lease under this root
            // before this store has ever written one, and it cannot create the
            // directory it would go in without racing whoever else is doing the
            // same — so the store makes the place its leases live when it makes
            // the root.
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(EpochLease.directory),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw DispatchRecordFault.cannotWrite("store root \(root.path): \(error)")
        }
    }

    /// Open an existing root for a reader that must never create or repair its
    /// inputs. The argv monitor is exactly that reader: making its absent root
    /// or epoch directory would turn a failed observation into a filesystem
    /// mutation by a process that owns no dispatch.
    public init(openingExistingRoot root: URL) throws {
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw DispatchRecordFault.cannotRead("store root \(root.path) does not exist")
        }
        self.root = root
        directoryFlush = .succeeding
        locking = .advisory
        recordingLockOrder = false
        observingBarriers = nil
    }

    /// The directory first, the lock second — the one place in this store where
    /// the order is not "lock, then everything".
    ///
    /// It is forced, and it costs nothing. The lock file lives INSIDE the
    /// dispatch directory, so until that directory exists there is nothing to
    /// open and no inode two claimants could agree on. Exclusive creation is
    /// already the whole cross-process race for a new identifier: the kernel
    /// grants the directory to exactly one claimant and every other is refused
    /// by name rather than adopting it (ADR 021 clause 3). The lock is then
    /// taken before a single byte of the record is installed, so no other
    /// process can interleave with an install it did not win.
    @discardableResult
    public func write(_ record: DispatchRecord) throws -> Durability {
        try write(record, owner: nil)
    }

    /// The same write, naming the epoch answerable for the record.
    ///
    /// Separate rather than a defaulted parameter because the plain form is what
    /// `DispatchRecords` requires, and a witness carrying a default argument does
    /// not satisfy a requirement without one. Passing `nil` says nothing about
    /// ownership; it never says the record is unowned.
    @discardableResult
    public func write(_ record: DispatchRecord, owner: Epoch?) throws -> Durability {
        let directory = self.directory(of: record.id)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        } catch let error as NSError
            where error.domain == NSCocoaErrorDomain
            && error.code == NSFileWriteFileExistsError {
            throw DispatchRecordRefusal.identifierAlreadyUsed(record.id)
        } catch {
            throw DispatchRecordFault.cannotWrite("reserving \(record.id.value): \(error)")
        }
        return try exclusively(record.id) { try install(record.owned(by: owner)) }
    }

    @discardableResult
    public func start(_ id: DispatchID) throws -> Durability {
        try start(id, owner: nil)
    }

    /// The same handover, naming the epoch answerable for the record.
    @discardableResult
    public func start(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            // Only from queued. A terminal record is not reopened, and a
            // running one is already where this would put it — so nothing is
            // installed, and saying `committed` would attest a durability this
            // call did nothing to establish.
            guard existing.state == .queued else {
                return .notCommitted(
                    "\(id.value) is already \(existing.state.rawValue); nothing was installed")
            }
            return try install(existing.started().owned(by: owner))
        }
    }

    /// A launch has been authorised: `queued` becomes `launching`
    /// (ADR 018 clause 14).
    ///
    /// The whole read-check-install runs under this dispatch's lock, so an
    /// ending committed by another cowork over the same root is either already
    /// on disk when this reads — and refused — or lands after the launching
    /// record is installed and is answered at registration. There is no third
    /// ordering in which both an ending and an authorisation believe they won.
    ///
    /// A record that has ended is refused BY NAME rather than reported as
    /// "nothing was installed", because the two are acted on differently: an
    /// ending that won means never spawn, and a failed write means try to
    /// understand why. Anything else non-queued is a second authorisation for
    /// one dispatch, which nothing may have.
    @discardableResult
    public func launching(_ id: DispatchID, owner: Epoch? = nil) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard !existing.state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
            }
            guard existing.state == .queued else {
                return .notCommitted(
                    "\(id.value) is already \(existing.state.rawValue); nothing was installed")
            }
            return try install(existing.launching().owned(by: owner))
        }
    }

    /// The spawn has been registered: `launching` becomes `running`.
    ///
    /// The other half of the handshake, and the place the launch race is
    /// settled. An ending that committed while the guardian was inside the
    /// spawn syscall is read here, under the lock, and refused by name — the
    /// spawn already happened and cannot be taken back, so learning the ending
    /// is the most that can be done and the guardian contains on it.
    @discardableResult
    public func spawned(_ id: DispatchID, owner: Epoch? = nil) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard !existing.state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
            }
            // Only from `launching`. A registration against a record nobody
            // authorised is a spawn this store never permitted, and installing
            // `running` for it would record a worker cowork cannot account for.
            guard existing.state == .launching else {
                return .notCommitted("""
                    \(id.value) is \(existing.state.rawValue) and authorised no launch; \
                    nothing was installed
                    """)
            }
            return try install(existing.spawned().owned(by: owner))
        }
    }

    /// Write down which worker this record is answerable for, and when its
    /// ceiling passes.
    ///
    /// **Its own write rather than an argument to `spawned`**, and the split is
    /// deliberate. `spawned` settles the launch race under the lock and refuses
    /// a record that authorised nothing; this states a fact about a process that
    /// now exists, and it has to be recordable for a DETACHED run whatever the
    /// state machine is doing — including, at adoption, for a record another
    /// process already moved to `running`.
    ///
    /// Only a detached run ever calls it. An attached worker's identity lives on
    /// the guardian holding it, in the process that owns the record, which is a
    /// better place than a file for a fact that dies with that process anyway.
    @discardableResult
    public func noteWorker(_ id: DispatchID, _ worker: RecordedWorker?,
                           deadline: Int? = nil, declarationToken: String? = nil,
                           owner: Epoch? = nil) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            // A terminal record is left exactly as it is. The run is over, so
            // there is no worker for anybody to go looking for, and writing one
            // now would send a later cowork after a process that has ended.
            guard !existing.state.isTerminal else {
                return .notCommitted("""
                    \(id.value) is \(existing.state.rawValue); no worker was recorded
                    """)
            }
            return try install(existing
                .observing(worker, deadline: deadline, declarationToken: declarationToken)
                .owned(by: owner ?? existing.owner))
        }
    }

    @discardableResult
    public func settle(_ id: DispatchID, as verdict: Verdict,
                       with output: RetainedOutput?) throws -> Durability {
        try settle(id, as: verdict, with: output, owner: nil)
    }

    /// The same ending, naming the epoch answerable for the record.
    ///
    /// A record another live process is answerable for is refused by name here,
    /// and nothing about it is read for authority, written, or touched
    /// (ADR 018 clause 15). The lease used to guard reconciliation alone, and
    /// this is the path a caller actually reaches: a cancellation arriving from
    /// a second cowork over one record root went straight to the install, so
    /// cowork published an ending for a worker nothing had stopped — a record
    /// terminal AND settled, which no later sweep revisits, over a worker no
    /// process was left holding.
    @discardableResult
    public func settle(_ id: DispatchID, as verdict: Verdict,
                       with output: RetainedOutput?, owner: Epoch?) throws -> Durability {
        guard verdict.state.isTerminal else {
            throw DispatchRecordRefusal.notAnEnding(verdict.state)
        }
        return try unlessALiveOwnerHoldsIt(id, claiming: owner) {
            try exclusively(id) {
                guard let existing = try read(id) else {
                    throw DispatchRecordRefusal.noSuchRecord(id)
                }
                guard !existing.state.isTerminal else {
                    throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
                }
                // The graph, not merely "non-terminal to terminal". A dispatch
                // nothing was handed cannot have succeeded (ADR 018 clause 1).
                guard existing.state.canEnd(as: verdict.state) else {
                    throw DispatchRecordRefusal.illegalEnding(id, from: existing.state,
                                                              to: verdict.state)
                }
                return try install(existing.settled(as: verdict, with: output).owned(by: owner))
            }
        }
    }

    /// The evidence that arrives after the ending has already been committed:
    /// what the worker said, whether its stream ended, and what containment
    /// found.
    ///
    /// It exists because a cancelled worker has usually said something before
    /// it was stopped, and that answer turns up once the ending is already on
    /// disk. It writes the settlement fields and NOTHING else — the verdict's
    /// state, its diagnostics and its strength cross untouched, because the
    /// first ending wins and evidence explains an ending rather than revising
    /// it (ADR 018 clauses 5 and 17).
    ///
    /// `expecting` is the generation the caller last saw. A claimant holding a
    /// pre-cancel snapshot is told it is stale rather than allowed to write
    /// over the settlement that replaced it; the bytes on disk are left exactly
    /// as they were.
    @discardableResult
    public func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                               output: RetainedOutput?, containment: Containment,
                               sawEOF: SawEOF, owner: Epoch? = nil) throws -> Durability {
        try settleEvidence(id, expecting: generation, output: output,
                           containment: containment, sawEOF: sawEOF,
                           owner: owner, usage: nil)
    }

    /// Settlement carrying usage the transport observed. `nil` usage means no
    /// observation was recorded — not an observed `not_reported` — and is the
    /// only honest answer for a path that never had a transport at all.
    public func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                               output: RetainedOutput?, containment: Containment,
                               sawEOF: SawEOF, owner: Epoch? = nil,
                               usage: UsageEvidence?) throws -> Durability {
        try settleEvidence(id, expecting: generation, output: output,
                           containment: containment, sawEOF: sawEOF, owner: owner,
                           usage: usage, continuationHandle: nil)
    }

    /// Settlement carrying the handle the capture read off stdout while the
    /// worker ran. It rides the install the evidence already pays for — a
    /// handle is a fact about the run that ended, established at the same
    /// moment as everything else here, and a write of its own would be a second
    /// chance for the file to have moved underneath it.
    public func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                               output: RetainedOutput?, containment: Containment,
                               sawEOF: SawEOF, owner: Epoch? = nil,
                               usage: UsageEvidence?,
                               continuationHandle handle: String?) throws -> Durability {
        try settleEvidence(id, expecting: generation, output: output, containment: containment,
                           sawEOF: sawEOF, owner: owner, usage: usage,
                           continuationHandle: handle, deliverables: [])
    }

    /// Settlement carrying what the worker REPORTED PRODUCING, off the statement
    /// it wrote through the declaration channel. It rides the install the
    /// evidence already pays for, exactly as the handle does and for its reason:
    /// this is a fact about the run that ended, established at the same moment
    /// as everything else here, and a write of its own would be a second chance
    /// for the file to have moved underneath it.
    public func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                               output: RetainedOutput?, containment: Containment,
                               sawEOF: SawEOF, owner: Epoch? = nil,
                               usage: UsageEvidence?,
                               continuationHandle handle: String?,
                               deliverables: [WorkerDeclaration.Deliverable])
        throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard existing.generation == generation else {
                return .notCommitted("""
                    \(id.value) has moved on to generation \(existing.generation.value); \
                    \(generation.value) is stale and nothing was installed
                    """)
            }
            return try install(existing.settling(output, containment: containment,
                                                 sawEOF: sawEOF)
                                         .carrying(usage: usage)
                                         .carrying(continuationHandle: handle)
                                         .carrying(deliverables: deliverables)
                                         .owned(by: owner))
        }
    }

    /// Write down where this dispatch's capture ended up.
    ///
    /// Its own call rather than a field on `settleEvidence`, because the two
    /// are independent and one can fail while the other succeeds. A seal that
    /// could not be written may change ONLY the capture state — it may never
    /// delay, erase or rewrite a verdict that has already committed (round 5,
    /// finding 8) — so this touches nothing else in the record and is refused
    /// by nothing about the ending.
    ///
    /// Unlike `amending`, a TERMINAL record is exactly what this is for: the
    /// generation is sealed after the worker is terminal, by definition.
    @discardableResult
    public func settleCapture(_ id: DispatchID, _ capture: CaptureState,
                              owner: Epoch? = nil) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            return try install(existing.capturing(capture).owned(by: owner))
        }
    }

    /// Write down what cowork DID about this dispatch's standing prose, without
    /// touching anything else the record says.
    ///
    /// Its own call rather than a use of `amending`, for the reason
    /// `settleCapture` is one: a TERMINAL record is exactly what half of this is
    /// for. The carrier is taken away when the dispatch settles, so the outcome
    /// of taking it away can only ever be written after the ending has already
    /// committed — and it may never delay, erase or rewrite the verdict that
    /// won.
    @discardableResult
    public func noteStanding(_ id: DispatchID, _ standing: StandingEvidence,
                             owner: Epoch? = nil) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            return try install(existing.carrying(standing: standing).owned(by: owner))
        }
    }

    /// Write down what HAPPENED about this dispatch's teardown, without
    /// touching anything else the record says (ADR 027 clause 8).
    ///
    /// On the `settleCapture` pattern and for its reason: a TERMINAL record is
    /// exactly what this is for — teardown only ever runs after the ending and
    /// its evidence have committed — and `notingTeardown` structurally cannot
    /// reach the verdict, containment or settlement fields.
    @discardableResult
    public func noteTeardown(_ id: DispatchID, _ fact: TeardownFact,
                             owner: Epoch? = nil) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            return try install(existing.notingTeardown(fact).owned(by: owner))
        }
    }

    /// Change the LIVE facts of a record — the conversation it is holding —
    /// under that record's own lock.
    ///
    /// The one path allowed to install a non-terminal state change after the
    /// launch handshake, and it exists because a turn claim has to be decided
    /// where an ending is: several cowork servers run over one root, so a
    /// caller that read the awaited turn, decided, and then wrote would let two
    /// replies read one turn and both be admitted. `decide` is handed the
    /// record as it reads INSIDE the lock, and whatever it throws travels out
    /// unchanged — a refusal decided on stale bytes is not a refusal.
    ///
    /// A record that has ENDED is refused by name. The first ending wins, and
    /// a conversation cannot be advanced past one.
    /// `decide` answers `nil` for a record that turns out to need nothing, and
    /// then NOTHING is installed — no generation is minted and no bytes move.
    /// A caller that had to return the record unchanged would pay a durable
    /// write per poll, and would bump a generation other claimants compare
    /// against.
    @discardableResult
    public func amending(_ id: DispatchID, owner: Epoch?,
                         _ decide: (DispatchRecord) throws -> DispatchRecord?) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard !existing.state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
            }
            guard let amended = try decide(existing) else {
                return .notCommitted(
                    "\(id.value) had nothing to change; nothing was installed")
            }
            return try install(amended.owned(by: owner))
        }
    }

    /// Write down that the evidence for an ending that already stands could not
    /// be kept.
    ///
    /// Only for a record that has ended. A settlement fault on a live dispatch
    /// would say the answer is not coming while the worker is still producing
    /// it, and a later reader could not tell that from a dispatch whose evidence
    /// really was lost.
    ///
    /// `reason` is not written into the record. `Settlement` has no room for
    /// one, and the obvious place to put it — the verdict's diagnostics — is
    /// exactly where it must not go: evidence explains an ending and never
    /// revises one (ADR 018 clause 5). It travels in the refusal instead, for
    /// whoever is deciding what to do about it.
    ///
    /// Generation-checked like `settleEvidence`, so a fault raised over a
    /// snapshot that has since been settled properly is refused rather than
    /// installed over the answer that arrived.
    @discardableResult
    public func failSettlement(_ id: DispatchID, expecting generation: Generation,
                               because reason: String, owner: Epoch? = nil) throws -> Durability {
        try exclusively(id) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard existing.generation == generation else {
                return .notCommitted("""
                    \(id.value) has moved on to generation \(existing.generation.value); \
                    \(generation.value) is stale and the fault (\(reason)) was not written down
                    """)
            }
            guard existing.state.isTerminal else {
                return .notCommitted("""
                    \(id.value) is \(existing.state.rawValue) and has no settlement to fault; \
                    (\(reason)) was not written down
                    """)
            }
            return try install(existing.settlementFailed().owned(by: owner))
        }
    }

    /// Write what owner loss means for a record whose owner has been PROVEN
    /// gone, under that record's lock and nobody else's.
    ///
    /// The caller must already hold the owner's epoch lease and must keep
    /// holding it until this returns. The order is the lease and then the
    /// dispatch lock, never the reverse: the reverse deadlocks, because this
    /// process would hold the dispatch lock waiting for the owner's lease while
    /// the owner holds its lease waiting for the dispatch lock (ADR 018
    /// clause 15).
    ///
    /// `decide` is handed the record as it reads INSIDE the lock — never the
    /// snapshot that chose which lease to take — and answers with what should
    /// replace it, or `nil` for a record that turns out to need nothing. The
    /// owner is re-checked here too: a record that has changed hands since the
    /// snapshot is left exactly as it is rather than settled on the strength of
    /// what it used to say.
    @discardableResult
    func reconciling(_ id: DispatchID, ownedBy epoch: Epoch,
                     _ decide: (DispatchRecord) -> DispatchRecord?) throws -> Durability {
        try exclusively(id, recordingOrder: true) {
            guard let existing = try read(id) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard existing.owner == epoch else {
                return .notCommitted("""
                    \(id.value) is no longer owned by \(epoch.value); nothing was installed
                    """)
            }
            guard let reconciled = decide(existing) else {
                return .notCommitted(
                    "\(id.value) had nothing owner loss could settle; nothing was installed")
            }
            return try install(reconciled)
        }
    }

    /// Every dispatch this store has written down, in no particular order.
    ///
    /// Directories only, and hidden names skipped, so the store's own `.epochs`
    /// and `.committed` are never mistaken for dispatches — and neither is any
    /// stray file that finds its way into the root.
    func identifiers() throws -> [DispatchID] {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles])
        } catch {
            throw DispatchRecordFault.cannotRead("listing \(root.path): \(error)")
        }
        return entries.compactMap { entry in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return nil }
            return DispatchID(value: entry.lastPathComponent)
        }
    }

    /// Where this epoch's lease lives — the file a process locks for its whole
    /// life to say it is still here, and the file another process must acquire
    /// before it may settle anything that epoch wrote.
    func leaseFile(of epoch: Epoch) -> URL {
        EpochLease.file(root: root, epoch: epoch)
    }

    /// The root this store serves. `Listing` needs it for the one fact a
    /// record cannot carry — which root it came from — because a cursor is
    /// validated against the root's identity, not against anything inside a
    /// record.
    var rootDirectory: URL { root }

    /// Where a candidate's record file would be. `Listing` checks existence,
    /// size and readability BEFORE decoding, because "reserved but empty",
    /// "too large to project" and "cannot be opened" are three different
    /// answers a caller acts on differently — and the decode path collapses
    /// all three into one thrown fault.
    func recordFile(of id: DispatchID) -> URL { file(of: id) }

    /// See `recordFile(of:)`: the directory whose continued existence tells a
    /// missing record file apart from a dispatch somebody removed.
    func dispatchDirectory(of id: DispatchID) -> URL { directory(of: id) }

    /// Whether a marker vouches for this record as it stands — the same
    /// question `persistence(of:)` answers, asked of a record the caller has
    /// already read, so a listing pays one decode per record rather than two.
    func isProven(_ record: DispatchRecord) -> Bool { proven(record) }

    /// Deliberately unlocked, unlike every path that writes.
    ///
    /// Installation is an atomic rename, so a reader already sees one whole
    /// record or the one before it and never half of either — the lock adds no
    /// truth here. And a status read is not authority: nothing is decided on
    /// the strength of how fresh it was, so waiting behind a writer holding the
    /// lock across two device flushes would buy a stall and nothing else — and
    /// it is a longer stall than it used to be, now that the drive is genuinely
    /// made to promise each one rather than the kernel merely asked. A claimant
    /// that intends to write re-reads under the lock (ADR 018 clause 15).
    ///
    /// It is also where a settlement meets what can be proved about it. A
    /// settlement installed by a write whose flush did not complete is visible
    /// to every reader and still unproven, and handing it over as `complete`
    /// vouches for survival nothing here established. Only this read qualifies
    /// it: the store's own write paths read under the lock and must see the
    /// bytes exactly as they are, or a reconciliation would install this
    /// derived answer as though somebody had written it down.
    public func record(_ id: DispatchID) throws -> DispatchRecord? {
        guard let record = try read(id) else { return nil }
        guard record.settlement == .complete, !proven(record) else { return record }
        return record.settlementUnproven()
    }

    /// What a later reader — a fresh process, or another cowork sharing this
    /// root — can PROVE about a record it did not write.
    ///
    /// `committed` only when a marker exists for the record's CURRENT
    /// generation. Keyed by generation and not by identifier alone, because a
    /// marker left by the first ending would otherwise vouch for every later
    /// write to the same record, including one whose flush failed.
    ///
    /// It does not throw. A record this store cannot read is a record whose
    /// commitment it cannot prove, and uncertainty is the only direction an
    /// error is allowed to point.
    public func persistence(of id: DispatchID) -> Persistence {
        guard let record = try? read(id) else { return .uncertain }
        return proven(record) ? .committed : .uncertain
    }

    /// Whether a marker vouches for this record as it stands.
    ///
    /// Keyed by the record's CURRENT generation, so a marker left by an earlier
    /// write cannot certify the one that replaced it.
    private func proven(_ record: DispatchRecord) -> Bool {
        FileManager.default.fileExists(atPath: marker(of: record.id, at: record.generation).path)
    }

    // MARK: -

    /// Claim this dispatch for one writer — across processes, and across store
    /// instances inside this one.
    ///
    /// It replaces the `NSLock` this store used to serialise on. That lock was
    /// on one INSTANCE: several cowork servers run over one record root, so two
    /// of them could read the same generation, both rename an ending over it,
    /// and both be told they won. Atomic rename stops a torn file; it never
    /// stopped two successful claims, and ADR 018 clause 5's exactly-one-ending
    /// rule did not hold across processes. Keeping the instance lock beside
    /// this one would leave two overlapping mechanisms to reason about for no
    /// gain — `RecordLock`'s keyed mutex already covers everything it covered.
    ///
    /// The whole read-check-install sequence runs inside, and the lock is given
    /// up only once the durability result is known. Releasing it earlier — say,
    /// after the rename and before the flush and the marker — would let the
    /// next claimant read a record whose commitment is still being decided.
    private func exclusively<T>(_ id: DispatchID, recordingOrder: Bool = false,
                                _ body: () throws -> T) throws -> T {
        guard case .advisory = locking else {
            if recordingOrder { note(.dispatch(id)) }
            return try body()
        }
        // A dispatch nobody wrote has no directory, so there is nowhere to put
        // its lock file and the open fails with ENOENT. Reporting that as a
        // write fault would say cowork broke, when what happened is that the
        // caller named something that does not exist — and the difference
        // between those two is the whole of ADR 016 clause 4. So the absence is
        // recognised here rather than discovered as an errno.
        //
        // Checked, not raced: a directory appearing between this and the open
        // only means the lock is taken normally, and one disappearing is a
        // damaged store that the body reports for itself.
        guard FileManager.default.fileExists(atPath: directory(of: id).path) else {
            throw DispatchRecordRefusal.noSuchRecord(id)
        }
        return try RecordLock(root: root, dispatch: id, file: lockFile(of: id)).withExclusion {
            if recordingOrder { note(.dispatch(id)) }
            return try body()
        }
    }

    /// Run `body` only for a record no OTHER live process is answerable for,
    /// and refuse by name when one is.
    ///
    /// The epoch written on a record says who wrote it and never that they have
    /// gone, so the proof is taken here rather than read off the record: the
    /// owner's lease is acquired NON-BLOCKINGLY and held for the whole of
    /// `body`. Acquisition is the liveness proof, and holding it throughout is
    /// the rest of it — a lease taken and let go proves nothing, because the
    /// owner may return the instant after and find its record already decided
    /// (ADR 018 clause 15).
    ///
    /// **The lease FIRST and the dispatch lock second**, the same order
    /// reconciliation takes them in and for the same reason: reversed, this
    /// would hold the dispatch lock while waiting on the lease of the very
    /// owner that is waiting for that lock. Nothing here ever waits for a
    /// lease, so there is no second wait for a cycle to close on.
    ///
    /// A caller naming no epoch is passed straight through. This store cannot
    /// tell one of those from the owner itself calling the plain form, and
    /// guessing would have a process refuse to end its own work; every ending
    /// cowork commits names the epoch it is answerable to.
    private func unlessALiveOwnerHoldsIt<T>(_ id: DispatchID, claiming ours: Epoch?,
                                            _ body: () throws -> T) throws -> T {
        // Read without the dispatch lock, and it decides only WHOSE lease to
        // reach for — everything the ending acts on is re-read under that lock,
        // because a read that took no lock is not authority. A record this
        // store cannot make sense of goes through to report its own fault
        // rather than being refused here as somebody else's.
        guard let ours, let theirs = try? read(id)?.owner, theirs != ours else {
            return try body()
        }
        guard let outcome = try RecordLock(leasing: leaseFile(of: theirs))
            .withExclusionIfFree(body)
        else {
            throw DispatchRecordRefusal.ownedElsewhere(id, by: theirs)
        }
        return outcome
    }

    /// Test seam only. Which lock a reconciliation took.
    ///
    /// A reconciliation is the one path in cowork that holds two locks at once,
    /// so it is the only one whose ORDER is a decision worth pinning.
    enum LockTaken: Equatable {
        case lease(Epoch)
        case dispatch(DispatchID)
    }

    /// Test seam only, and empty unless `recordingLockOrder` was asked for.
    ///
    /// It records the locks a reconciliation takes and nothing else. Ordinary
    /// writes take no lease, so their order is not the thing in question and
    /// logging them would only bury it.
    var lockOrder: [LockTaken] {
        orderGate.lock()
        defer { orderGate.unlock() }
        return order
    }

    /// Test seam only. See `lockOrder`.
    func note(_ lock: LockTaken) {
        guard recordingLockOrder else { return }
        orderGate.lock()
        defer { orderGate.unlock() }
        order.append(lock)
    }

    private func directory(of id: DispatchID) -> URL {
        root.appendingPathComponent(id.value)
    }

    /// Where this dispatch's exclusion lives: its own file, permanent for as
    /// long as the dispatch directory is.
    ///
    /// Never `record.json`. `replaceItemAt` gives that path a NEW inode while a
    /// held descriptor stays attached to the old one, so after the very first
    /// write two claimants would be locking different files and both would win.
    /// This one is created once, never staged over, never truncated and never
    /// collected — and `record.` names inside a dispatch directory are this
    /// store's own, so nothing else can take it.
    func lockFile(of id: DispatchID) -> URL {
        directory(of: id).appendingPathComponent("record.lock")
    }

    private func file(of id: DispatchID) -> URL {
        directory(of: id).appendingPathComponent("record.json")
    }

    private func marker(of id: DispatchID, at generation: Generation) -> URL {
        root.appendingPathComponent(Self.markers)
            .appendingPathComponent("\(id.value).\(generation.value)")
    }

    /// Write the whole record beside its destination, flush it to the device,
    /// rename it over, flush the directory so the rename itself survives, and
    /// only then leave the marker that says all of that worked.
    ///
    /// Every step earns its place. Staging and renaming means a reader sees the
    /// old record or the new one, never half of either. Flushing the file means
    /// the drive has the bytes, not that the kernel accepted them. Flushing the
    /// directory means the *name* is on the drive too — a rename that reached
    /// no further than a cache leaves a dispatch that was acknowledged and then
    /// vanished (ADR 021 clauses 4 and 6).
    ///
    /// The order of the last two is the whole design. The marker is written
    /// AFTER the flush and never before, so failing to write it produces false
    /// uncertainty and never a false claim of commitment. That asymmetry is
    /// what makes the answer safe to act on: cowork may understate what it
    /// knows about a record, never overstate it.
    ///
    /// Nothing after the rename throws. Once the record is installed a reader
    /// can already see it, and a throw there would report as "nothing happened"
    /// a write that plainly did.
    private func install(_ record: DispatchRecord) throws -> Durability {
        // The rule at BOTH ends, over the same function and never a second
        // spelling of it. Validated on read alone, a bad writer succeeds and
        // every later read fails — the damage committed by the one component
        // that could have prevented it, and discovered by every component that
        // cannot. Nothing has been staged yet, so a refusal here leaves the
        // record exactly as it was rather than half-changed.
        let stored = Stored(record).terminalCause
        do {
            _ = try TerminalCause.decoded(state: record.state, version: Stored.currentVersion,
                                          timeoutLimit: stored.timeoutLimit,
                                          timeoutPhase: stored.timeoutPhase,
                                          cancellationCause: stored.cancellationCause)
        } catch {
            throw DispatchRecordFault.cannotWrite("recording \(record.id.value): \(error.reason)")
        }
        // Minted here rather than taken from the caller: a generation counts
        // successful installs, and one a caller could choose would let a stale
        // writer name the generation it wished it had.
        let generation = Generation(value: record.generation.value + 1)
        let destination = file(of: record.id)
        let directory = destination.deletingLastPathComponent()
        let staged = directory.appendingPathComponent("record.\(UUID().uuidString).staging")
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let encoded = try encoder.encode(Stored(record.installed(as: generation)))

            // Created 0600 from the start rather than chmod-ed afterwards:
            // between the two there is a window where the task is readable by
            // anyone, and the task is the private part.
            guard FileManager.default.createFile(atPath: staged.path, contents: encoded,
                                                 attributes: [.posixPermissions: 0o600])
            else {
                throw DispatchRecordFault.cannotWrite("staging \(record.id.value)")
            }
            try flush(staged, issuing: .stagedRecord)
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
        } catch let fault as DispatchRecordFault {
            try? FileManager.default.removeItem(at: staged)
            throw fault
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw DispatchRecordFault.cannotWrite("recording \(record.id.value): \(error)")
        }

        do {
            try flushDirectory(directory)
            try mark(record.id, at: generation)
        } catch {
            return .installedButNotFlushed(generation, because: "\(error)")
        }
        return .committed(generation)
    }

    /// Leave the proof that this generation reached the device.
    ///
    /// Its own file, and empty: what it says is said entirely by existing under
    /// a name carrying the identifier and the generation, so there is no
    /// content a partial write could damage into a different answer.
    private func mark(_ id: DispatchID, at generation: Generation) throws {
        let directory = root.appendingPathComponent(Self.markers)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw DispatchRecordFault.cannotWrite("opening \(directory.path): \(error)")
        }
        let marker = marker(of: id, at: generation)
        guard FileManager.default.createFile(atPath: marker.path, contents: Data(),
                                             attributes: [.posixPermissions: 0o600])
        else {
            throw DispatchRecordFault.cannotWrite("marking \(id.value).\(generation.value)")
        }
        // The directory, and not the marker itself. A name that exists only in
        // cache proves nothing, so the directory holding the name is flushed —
        // but the file under that name is zero bytes and says everything it says
        // by existing, so flushing its own inode promised nothing the directory
        // flush does not already promise. It was habit, not durability.
        //
        // Nothing is lost by dropping it. ADR 018 clause 17 pins the ORDER, that
        // the marker is written only after the record and its directory have
        // flushed, and never the marker's own durability; the record reached the
        // device two barriers ago, before this file existed, so no crash can
        // leave this name behind without the record it vouches for. A marker
        // that does not survive reads as absent, and absent means uncertain —
        // the direction clause 17 requires every error to point.
        try flush(directory, issuing: .markerDirectory)
    }

    /// The dispatch directory's flush, which a test can steer.
    ///
    /// Only this one. The file's flush and the rename still work, so the record
    /// is genuinely installed and genuinely unproven — the state the marker
    /// exists to describe, and the state no real filesystem will produce on
    /// demand.
    private func flushDirectory(_ url: URL) throws {
        switch directoryFlush {
        case .succeeding:
            try flush(url, issuing: .dispatchDirectory)
        case .failing:
            throw DispatchRecordFault.cannotWrite("flushing \(url.path): the device refused")
        case .unsupported:
            // Raised exactly as the real errno is, and never answered by
            // dropping to `fsync`. A store that cannot make a drive promise
            // anything and calls the result committed is the untruth this whole
            // change exists to remove.
            throw Self.cannotPromiseTheDevice(url.path)
        }
    }

    /// Make the DRIVE promise the write, not merely the operating system.
    ///
    /// `F_FULLFSYNC` rather than the `fsync` that stood here until 2026-08-04.
    /// On macOS `fsync` returns once the kernel has handed the write on; the
    /// drive may still be holding it in its own cache and may still reorder it,
    /// so a store built on `fsync` while describing itself as surviving a power
    /// cut was describing something it had not done. It was measured before it
    /// was chosen: tens of times slower, and some forty milliseconds across a
    /// whole dispatch, which is nothing beside a job counted in seconds. That
    /// is the price of the difference between having written a record down and
    /// believing one was written down.
    ///
    /// `ENOTSUP` is a fact about the store and travels out like any other
    /// failure. Falling back here would be the same untruth in a quieter form:
    /// the weaker guarantee, still called durable, with nobody told.
    ///
    /// `issuing` names which of the three sites this is, and is reported to the
    /// observer after the drive has acknowledged. The seam watches; it does
    /// not decide whether this call runs.
    private func flush(_ url: URL, issuing barrier: Barrier) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else {
            throw DispatchRecordFault.cannotWrite("opening \(url.path) to flush: errno \(errno)")
        }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_FULLFSYNC) != -1 else {
            // Read before anything else can touch it — `errno` is overwritten
            // by the next failing call, and a fault naming the wrong reason
            // sends whoever reads it after the wrong problem.
            let failure = errno
            guard failure != ENOTSUP else { throw Self.cannotPromiseTheDevice(url.path) }
            throw DispatchRecordFault.cannotWrite("flushing \(url.path): errno \(failure)")
        }
        observingBarriers?(barrier)
    }

    /// One wording for a filesystem that cannot make the drive promise the
    /// write, wherever it is discovered.
    ///
    /// Shared between the real `ENOTSUP` and the seam that stands in for it,
    /// because they are the same fact about the store, and two spellings would
    /// have whoever reads the fault looking for two problems.
    private static func cannotPromiseTheDevice(_ path: String) -> DispatchRecordFault {
        .cannotWrite("""
            flushing \(path): this filesystem cannot make the device promise the write \
            (ENOTSUP), so nothing written through it may be called durable
            """)
    }

    private func read(_ id: DispatchID) throws -> DispatchRecord? {
        let file = file(of: id)
        guard FileManager.default.fileExists(atPath: file.path) else {
            // A reserved directory with no record in it is the mark of a write
            // that died halfway. "Nothing was ever here" would be a different
            // statement, and an untrue one (ADR 021 clause 11).
            guard !FileManager.default.fileExists(atPath: directory(of: id).path) else {
                throw DispatchRecordFault.cannotRead("\(id.value) was reserved but never recorded")
            }
            return nil
        }
        do {
            return try JSONDecoder().decode(Stored.self, from: Data(contentsOf: file)).record()
        } catch let fault as DispatchRecordFault {
            throw fault
        } catch {
            // A record that cannot be read is a fault, never an absent
            // dispatch: the difference between "this never happened" and
            // "cowork cannot tell you what happened" is the whole product.
            throw DispatchRecordFault.cannotRead("reading \(id.value): \(error)")
        }
    }
}

/// The record as it sits on disk. Separate from `DispatchRecord` so the
/// in-memory type stays free to change shape without rewriting every stored
/// record, and so the stored form is something a person can read.
private struct Stored: Codable {
    /// Which schema wrote these bytes. Written so a later build can refuse a
    /// record it cannot read rather than guess at it; an absent one means the
    /// build before generations, containment, EOF and settlement existed.
    let version: Int
    let id: String
    let backend: String
    let task: String
    /// What whoever handed the work over said it was for. Absent on every
    /// record written before intents existed, and that absence is history at
    /// any version: the demand that a dispatch carry one is made of the caller,
    /// at the tool, and cannot be made of bytes already on disk.
    let intent: String?
    let workspacePath: String?
    let workspaceDevice: UInt64?
    let workspaceInode: UInt64?
    let state: DispatchState
    let verdictState: DispatchState?
    let verdictDiagnostics: [String]?
    let verdictStrength: Verdict.Strength?
    let output: RetainedOutput?
    let generation: UInt64
    let containment: Containment
    let sawEOF: SawEOF
    let settlement: Settlement
    /// Which process is answerable for this record. Stored as the bare epoch
    /// value, because it has to be readable by a person deciding which process
    /// to look for.
    let owner: String?
    /// The immediate accepting dispatch and original server root that were
    /// recorded at admission. Both are optional because a record written before
    /// ADR 015 carries neither; absence is history, never permission to infer.
    let parent: String?
    let root: String?
    /// The cause a `timed_out` or `cancelled` record carries. Three fields
    /// rather than one nested object, because the rule that validates them is
    /// about the COMBINATION and reads better against the flat spellings a
    /// person sees in the file.
    ///
    /// camelCase, matching `verdictState` and `sawEOF`; the record LINES a
    /// caller reads stay kebab, which has always been a different surface.
    let timeoutLimit: String?
    let timeoutPhase: String?
    let cancellationCause: String?
    /// The conversation, if this dispatch is holding one. The driver is stored
    /// with its fingerprint rather than only its name, so a process that cannot
    /// supply the driver can still report exactly what was frozen.
    let sessionDriver: String?
    let sessionDriverVersion: String?
    let sessionDriverFingerprint: String?
    let sessionCurrentTurn: Int?
    let sessionLastSuccessfulTurn: Int?
    let sessionInputTransfer: String?
    /// Where the retained output is in its one life, as two flat strings: the
    /// case, and whichever single fact that case carries — a reason for the
    /// two that have one, and the generation identifier for the one that names
    /// a file. Flat rather than nested, so a person reading `record.json` sees
    /// which case it is and why without parsing anything.
    ///
    /// ABSENT is meaningful and is the reason both are optional: a record
    /// written by a build that captured nothing has neither, and reading that
    /// as an empty capture would invent an end-of-file and a zero byte count
    /// for a channel nobody watched.
    let captureState: String?
    let captureDetail: String?
    /// Usage evidence the transport reported, as four flat fields: the source
    /// word, and each count that was actually read. Flat rather than nested,
    /// for the reason capture is: a person reading `record.json` sees which
    /// observation was made and which numbers arrived without parsing anything.
    ///
    /// ABSENT is meaningful and is the reason every field is optional: a record
    /// written before usage evidence existed has none of them, and reading that
    /// as `not_reported` would invent an assertion nobody made. An observed
    /// `not_reported` writes the source and leaves the counts absent.
    let usageSource: String?
    let usagePromptTokens: Int?
    let usageCompletionTokens: Int?
    let usageTotalTokens: Int?
    /// The standing prose this dispatch carried, and every stage of carrying it
    /// that cowork OBSERVED. Flat rather than nested, for the reason the
    /// capture and cause fields are: a person reading `record.json` sees what
    /// was asked for, where it went and what became of it without parsing
    /// anything.
    ///
    /// The prose is retained as bytes (ADR 025 clause 10) so a later reader can
    /// see what constraints the work was done under. Inside the record and
    /// never beside it: a standalone file whose bytes ARE the prose is a
    /// CARRIER, and an endpoint dispatch must have none.
    let standingProse: String?
    let standingBytes: Int?
    /// The carrier as a LATER process can find it again — the name, and what
    /// makes it that file rather than whatever now answers to the name. Both
    /// halves or neither: a path with no identity is a licence to unlink a
    /// stranger's file.
    let standingCarrierPath: String?
    let standingCarrierDevice: UInt64?
    let standingCarrierInode: UInt64?
    let standingOffered: String?
    let standingCleanup: String?
    /// What this dispatch froze about continuing. NESTED rather than flattened,
    /// which is the one place this file departs from its own habit and does so
    /// on purpose: the flat fields above are each one fact, and this is a
    /// structured MEASUREMENT — an issuer's whole identity, plus the transition
    /// a caller approved — whose parts mean nothing apart from each other.
    ///
    /// No resolved value is in here. The configured environment enters as
    /// commitments, so a person reading `record.json` can see WHICH entries were
    /// pinned and can recover none of them.
    let continuation: ContinuationEvidence?
    /// The handle this dispatch's worker ISSUED, captured off its stdout while
    /// the bytes went past. Flat and one field, on this file's own habit.
    ///
    /// **Added WITHOUT moving the version, deliberately, and it is the one
    /// place this file departs from the rule stated above it.** Every
    /// version-gated field here answers a question where absence could be
    /// DAMAGE — a record claiming to name its snapshot and not naming it. This
    /// one cannot: absence means "the build that sealed these bytes never
    /// looked", which is what it means for every record on every disk, and
    /// there is no reading of it that could be damage. And the cost of a bump
    /// is measured rather than theoretical — six cowork servers on older builds
    /// are reading this same store for `list` and `status` right now, and a
    /// version they do not know is a record they refuse.
    let continuationHandle: String?
    /// WHAT THE WORKER REPORTED PRODUCING — see `DispatchRecord.deliverables`.
    ///
    /// Added WITHOUT moving the version, on exactly the handle's reasoning
    /// above: absence means "the worker reported nothing", which is what it
    /// means for every record on every disk, and there is no reading of it that
    /// could be damage. An older reader ignores an unknown key; a version it
    /// does not know is a record it refuses.
    ///
    /// ABSENT rather than `[]` for a dispatch that produced nothing, so this
    /// build does not write an assertion — "asked, and said none" — into every
    /// record it seals.
    let deliverables: [WorkerDeclaration.Deliverable]?
    /// HOW HARD this dispatch was told to think, when a caller said. Optional
    /// at every version and decoded the same way the handle above is, so an
    /// older reader ignores it rather than refusing the record.
    let effort: String?
    /// WHICH TOOL SERVERS this dispatch's worker was given, by NAME and in the
    /// order the caller named them. Optional at every version and decoded the
    /// way the effort above is, so an older reader ignores it rather than
    /// refusing the record. Names only — see `DispatchRecord.toolServers`.
    let toolServers: [String]?
    /// WHERE a named server was pointed, for the entries a caller qualified —
    /// keyed by the server's name, and absent entirely for the ordinary dispatch
    /// that qualified none. A SEPARATE key rather than a richer `toolServers`,
    /// on this file's standing contract: the names key keeps its type and its
    /// bytes, so a reader that predates this ignores an override rather than
    /// refusing a record it can otherwise read whole.
    ///
    /// Overrides, never definitions — no command and no argument array is
    /// written here. See `DispatchRecord.toolServers` for why that distinction is
    /// what makes storing this safe, and why NOT storing it would break resume.
    let toolServerEnvironments: [String: [String: String]]?
    /// WHICH ROUTE this dispatch took and WHICH MODEL it ran. Three flat
    /// fields, on this file's own habit: a person reading `record.json` sees
    /// which kind of backend ran, which row, and on which model, without
    /// parsing anything.
    ///
    /// `route` absent means one of two completely different things, and the
    /// VERSION is what tells them apart: below
    /// `DispatchRoute.versionThatCarriesAModelRoute` it is history, and at or
    /// above it is damage. `routeRow` and `routeModel` are absent for an
    /// exact-name CLI dispatch, whose row IS the record's own `backend` and
    /// which carries no model at all.
    let route: String?
    let routeRow: String?
    let routeModel: String?
    /// Whether COWORK created this dispatch's directory (ADR 027 clause 1),
    /// and whether a spawn was ever registered for it (risk R3). Both default
    /// to `false` on absence, because absence is history and the truthful
    /// reading of history is that neither was ever established.
    let provisioned: Bool
    let everSpawned: Bool
    /// The teardown the caller declared, birth-frozen: the argv whole, and the
    /// recorded ending set as raw-value strings. Flat, on this file's own
    /// habit — a person reading `record.json` sees what would run and when
    /// without parsing anything. Absent for the undeclared dispatch, which is
    /// the opt-out and not a gap.
    let teardownArgv: [String]?
    let teardownEndings: [String]?
    /// The two-stage fact (ADR 027 clause 8), flat. The hook stage is present
    /// exactly when `teardownHookDeadlineExpired`, `teardownHookDiagnostics`
    /// or `teardownHookFault` is — never keyed off the exit, which is
    /// legitimately absent for a hook the deadline killed, one that never
    /// started, and one something else signalled.
    /// Stage zero: the run began. Written before anything is spawned, so the
    /// window between the gates releasing and an outcome existing is a fact on
    /// the record rather than a gap a reader has to guess about.
    let teardownStarted: Bool?
    let teardownHookExit: Int32?
    let teardownHookDeadlineExpired: Bool?
    let teardownHookDiagnostics: String?
    /// Why the hook stage produced no outcome, absent for a hook that answered
    /// for itself. A fault word this build does not know reads as absent on
    /// the `standingOffered` precedent — the skew is toward saying less, never
    /// toward inventing an outcome.
    let teardownHookFault: String?
    let teardownReclaim: String?
    /// How this dispatch's worker was held: `attached` or `detached`. Absent is
    /// `attached` at every version — every record ever written before this key
    /// existed describes a worker that died with its parent, which is what the
    /// word says, so its absence is history and never damage.
    let attachment: String?
    /// The worker a later cowork has to find, as the pair that identifies it.
    /// Flattened like every other composite here, so the stored form stays
    /// something a person can read.
    ///
    /// **Three keys, and a reader that has fewer than three has none.** Half a
    /// pair is not an identity: a pid without its start time invites exactly the
    /// reuse kill the pair exists to prevent, so the rebuild below refuses to
    /// assemble a worker out of a subset.
    let workerPID: pid_t?
    let workerStartedSeconds: Int64?
    let workerStartedMicroseconds: Int64?
    let workerGroup: pid_t?
    /// The absolute second this run's ceiling passes — the one wall-clock field
    /// in this record, because a `ContinuousClock` instant means nothing to
    /// another process. Absent is NO ceiling and never a distant one.
    let deadlineUnixSeconds: Int?
    /// The row's rules as this dispatch was born under them, for a DETACHED run
    /// alone — see `DispatchRecord.verdictRule`. Absent is `exit_code` and
    /// `raw`, which is what an attached record and every record written before
    /// this existed ran under.
    let verdictRule: String?
    let outputKind: String?
    /// The secret this run's declaration channel and worker journal are sealed
    /// with — see `DispatchRecord.declarationToken`. Written for every run that
    /// got a channel since 2026-09-03, attached and detached alike; absent on a
    /// record written before that, and on any run whose channel could not be
    /// made.
    let declarationToken: String?
    /// The NAME of the credential a detached run was launched with — see
    /// `DispatchRecord.credentialReference`. A reference, never a value.
    let credentialReference: String?
    /// The digest of the configuration snapshot that admitted this dispatch
    /// (ADR 005 clause 8), birth-frozen. One flat field, on this file's own
    /// habit: a person reading `record.json` sees which snapshot authorised the
    /// work beside everything else about it, without parsing anything.
    ///
    /// camelCase, matching `verdictState`, `sawEOF` and `standingCarrierPath`;
    /// the record LINE a caller reads stays kebab —
    /// `configuration-snapshot-revision`, the same key `capabilities` and
    /// `hands` open with — which has always been a different surface.
    ///
    /// Absence means one of two completely different things, and the VERSION is
    /// what tells them apart, exactly as it does for `route`: below
    /// `DispatchRecord.versionThatCarriesASnapshotRevision` it is history, and
    /// at or above it is damage.
    let configurationSnapshotRevision: String?

    /// WHICH TEMPLATE composed this dispatch's task (ADR 013 clause 6). Three
    /// flat fields rather than a nested object, beside the teardown family and
    /// for its reason: a reader grepping a record file finds them without
    /// parsing anything.
    ///
    /// Absence is ALWAYS "no role" and makes no demand at any version. That is
    /// not laxity, it is what absence has meant on every record ever written:
    /// a dispatch nobody started through a role tool. There is no reading of it
    /// that could be damage, so there is nothing here for a version to tell
    /// apart.
    let roleName: String?
    let roleDigest: String?
    let roleOrigin: String?
    /// Optional so old ungrouped records remain byte-for-byte readable. A
    /// present empty list is not written: no tags is the ordinary default.
    let tags: [String]?
    /// The accepting process's mechanically observed origin. Its object shape
    /// belongs to the durable record so later readers never consult themselves.
    let origin: DispatchOrigin?

    /// The three cause fields as the validator reads them, so the writer and
    /// the reader ask one function one question about one triple.
    var terminalCause: (timeoutLimit: String?, timeoutPhase: String?, cancellationCause: String?) {
        (timeoutLimit, timeoutPhase, cancellationCause)
    }

    /// What this build writes.
    ///
    /// Bumped to 4 with the terminal-cause rule, and the bump IS the rule's
    /// scope. Version 3 was the shape before a `cancelled` record had to say
    /// whose ending it was, so a record claiming 3 is held to what its writer
    /// could actually have written — and one claiming 4 is held to everything
    /// this build knows.
    ///
    /// Bumped again to 5 with the route, in the same commit that adds the
    /// field, because a field added without moving the version is exactly the
    /// mistake `versionThatDemandsACause` is a monument to: the stored version
    /// had not moved, so nothing could tell an old record from a broken new one.
    ///
    /// And to 6 with the teardown family, in the same commit once more. The
    /// route-absence damage rule below uses `>=`, so it keeps working
    /// unchanged; the teardown fields themselves make no demand at any
    /// version — their absence is always read as the truthful defaults,
    /// because an old build reading a v6 record skews toward a silent leak and
    /// never toward a wrong delete (the accepted R7).
    ///
    /// And to 7 with the configuration snapshot revision, in the same commit
    /// once more. It is the HIGHEST version this build writes rather than the
    /// only one: see `init(_:)`, which stamps 6 for a record that names no
    /// snapshot, so the demand below is only ever made of bytes whose writer
    /// really did have a revision to write.
//: @use-case:dispatch.tags.persist_as_optional_worker_metadata
    static let currentVersion = DispatchRecord.versionThatCarriesTags

    init(_ record: DispatchRecord) {
        // The version says what these bytes CLAIM to carry, so it moves with
        // what is actually in them. A record admitted by this build names its
        // snapshot and is stamped 7; one rebuilt from history, or written by
        // any path that never had a configuration to derive one from, names
        // none and is stamped 6 — the version its content matches. Stamping 7
        // over an absent revision would be this build manufacturing the exact
        // damage the reader is there to refuse.
        // The snapshot revision is the lone version-gated REQUIRED field. A
        // record without it must stay below version 7 even when it carries
        // optional later metadata such as tags: stamping it 10 would claim
        // the required snapshot exists and make the bytes unreadable. Tags,
        // roles, and intents are deliberately optional at every version, so
        // their presence cannot make that false claim.
        version = record.origin != nil
            ? DispatchRecord.versionThatCarriesOrigin
            : (record.configurationSnapshotRevision == nil
                ? TeardownDeclaration.versionThatCarriesATeardown
                : (!record.tags.isEmpty
                ? DispatchRecord.versionThatCarriesTags
                : (record.intent != nil
                    ? DispatchRecord.versionThatCarriesAnIntent
                    : (record.role != nil
                        ? DispatchRecord.versionThatCarriesARole
                        : DispatchRecord.versionThatCarriesASnapshotRevision))))
        configurationSnapshotRevision = record.configurationSnapshotRevision
        roleName = record.role?.name
        roleDigest = record.role?.digest
        roleOrigin = record.role?.origin.rawValue
        id = record.id.value
        backend = record.backend
        task = record.task
        intent = record.intent
        tags = record.tags.isEmpty ? nil : record.tags
        origin = record.origin
//: @use-case:end dispatch.tags.persist_as_optional_worker_metadata
        workspacePath = record.workspace?.path
        workspaceDevice = record.workspace?.identity.device
        workspaceInode = record.workspace?.identity.inode
        state = record.state
        verdictState = record.verdict?.state
        verdictDiagnostics = record.verdict?.diagnostics
        verdictStrength = record.verdict?.strength
        output = record.output
        generation = record.generation.value
        containment = record.containment
        sawEOF = record.sawEOF
        settlement = record.settlement
        owner = record.owner?.value
        parent = record.lineage?.parent
        root = record.lineage?.root
        let cause = record.verdict?.cause?.stored
        timeoutLimit = cause?.timeoutLimit
        timeoutPhase = cause?.timeoutPhase
        cancellationCause = cause?.cancellationCause
        sessionDriver = record.session?.driver.identifier
        sessionDriverVersion = record.session?.driver.version
        sessionDriverFingerprint = record.session?.driver.fingerprint
        sessionCurrentTurn = record.session?.currentTurn
        sessionLastSuccessfulTurn = record.session?.lastSuccessfulTurn
        sessionInputTransfer = record.session?.inputTransfer?.rawValue
        captureState = record.capture?.stored.state
        captureDetail = record.capture?.stored.detail
        usageSource = record.usage?.source.rawValue
        usagePromptTokens = record.usage?.promptTokens
        usageCompletionTokens = record.usage?.completionTokens
        usageTotalTokens = record.usage?.totalTokens
        standingProse = record.standing?.prose
        standingBytes = record.standing?.requestedBytes
        standingCarrierPath = record.standing?.claim?.path
        standingCarrierDevice = record.standing?.claim?.identity.device
        standingCarrierInode = record.standing?.claim?.identity.inode
        standingOffered = record.standing?.carriage?.rawValue
        standingCleanup = record.standing?.cleanup?.rawValue
        continuation = record.continuation
        continuationHandle = record.continuationHandle
        deliverables = record.deliverables.isEmpty ? nil : record.deliverables
        effort = record.effort
        // Absent rather than empty for a dispatch that named none, so a record
        // written before this field existed and one written after it are the
        // same bytes.
        toolServers = record.toolServers.isEmpty ? nil : record.toolServers.map(\.name)
        // Absent for a dispatch that qualified none, so the bytes of every
        // record written by the build before this one are unchanged.
        let pointed = record.toolServers.filter { !$0.environment.isEmpty }
        toolServerEnvironments = pointed.isEmpty
            ? nil
            : Dictionary(pointed.map { ($0.name, $0.environment) },
                         uniquingKeysWith: { _, last in last })
        route = record.route.storedWord
        routeRow = record.route.storedRow
        routeModel = record.route.storedModel
        provisioned = record.provisioned
        everSpawned = record.everSpawned
        teardownArgv = record.teardown?.argv
        teardownEndings = record.teardown.map { $0.endings.map(\.rawValue).sorted() }
        teardownStarted = record.teardownFact?.started
        teardownHookExit = record.teardownFact?.hook?.exit
        teardownHookDeadlineExpired = record.teardownFact?.hook?.deadlineExpired
        teardownHookDiagnostics = record.teardownFact?.hook?.diagnostics
        teardownHookFault = record.teardownFact?.hook?.fault?.rawValue
        teardownReclaim = record.teardownFact?.reclaim?.rawValue
        attachment = record.attachment.rawValue
        workerPID = record.worker?.pid
        workerStartedSeconds = record.worker?.started.seconds
        workerStartedMicroseconds = record.worker?.started.microseconds
        workerGroup = record.worker?.group
        deadlineUnixSeconds = record.deadline
        verdictRule = record.verdictRule?.rawValue
        outputKind = record.outputKind?.rawValue
        declarationToken = record.declarationToken
        credentialReference = record.credentialReference
    }

    /// Decoded by hand, because the synthesised decoder would refuse every
    /// record the current build has already written. The new fields are not
    /// optional, so their absence would be a decode failure — and every
    /// existing dispatch on a user's disk would become unreadable the moment
    /// they upgraded.
    ///
    /// What each absence is read as is a decision about truth, not a default.
    /// An absent `sawEOF` is `unknown` and never `no`: the build that wrote the
    /// record never watched for EOF, and `no` would claim cowork saw a stream
    /// stop short when it saw nothing. An absent containment is `unchecked` for
    /// the same reason — nobody looked. An absent settlement is `complete` for
    /// a terminal record, because the build that wrote it settled its output in
    /// the same call that committed the ending and left nothing draining, and
    /// `pending` otherwise. An absent generation is 0: no install this build can
    /// account for, so no marker can vouch for it. An absent owner is UNOWNED,
    /// and never this process — the record was written before leases existed,
    /// and the build that wrote it may still be running the worker.
    init(from decoder: any Decoder) throws {
        let stored = try decoder.container(keyedBy: CodingKeys.self)
        version = try stored.decodeIfPresent(Int.self, forKey: .version) ?? 1
        id = try stored.decode(String.self, forKey: .id)
        backend = try stored.decode(String.self, forKey: .backend)
        task = try stored.decode(String.self, forKey: .task)
        // `decodeIfPresent`, at every version. A record from before intents has
        // none and never will; demanding one of those bytes would refuse every
        // dispatch on every disk that predates this field.
        intent = try stored.decodeIfPresent(String.self, forKey: .intent)
        tags = try stored.decodeIfPresent([String].self, forKey: .tags)
        origin = version >= DispatchRecord.versionThatCarriesOrigin
            ? try stored.decode(DispatchOrigin.self, forKey: .origin)
            : try stored.decodeIfPresent(DispatchOrigin.self, forKey: .origin)
        workspacePath = try stored.decodeIfPresent(String.self, forKey: .workspacePath)
        workspaceDevice = try stored.decodeIfPresent(UInt64.self, forKey: .workspaceDevice)
        workspaceInode = try stored.decodeIfPresent(UInt64.self, forKey: .workspaceInode)
        state = try stored.decode(DispatchState.self, forKey: .state)
        verdictState = try stored.decodeIfPresent(DispatchState.self, forKey: .verdictState)
        verdictDiagnostics = try stored.decodeIfPresent([String].self, forKey: .verdictDiagnostics)
        verdictStrength = try stored.decodeIfPresent(Verdict.Strength.self, forKey: .verdictStrength)
        output = try stored.decodeIfPresent(RetainedOutput.self, forKey: .output)
        generation = try stored.decodeIfPresent(UInt64.self, forKey: .generation) ?? 0
        containment = try stored.decodeIfPresent(Containment.self, forKey: .containment) ?? .unchecked
        sawEOF = try stored.decodeIfPresent(SawEOF.self, forKey: .sawEOF) ?? .unknown
        settlement = try stored.decodeIfPresent(Settlement.self, forKey: .settlement)
            ?? (state.isTerminal ? .complete : .pending)
        owner = try stored.decodeIfPresent(String.self, forKey: .owner)
        // A lineage absent from history remains absent. Deriving here would
        // turn a later reader into the author of attribution it never saw.
        parent = try stored.decodeIfPresent(String.self, forKey: .parent)
        root = try stored.decodeIfPresent(String.self, forKey: .root)
        // Read as STRINGS and validated in `record()`, never decoded straight
        // into their enums. A spelling outside the vocabulary has to be
        // refusable as the damage it is, with the word quoted back; a decode
        // failure here would say only that some key somewhere was wrong.
        timeoutLimit = try stored.decodeIfPresent(String.self, forKey: .timeoutLimit)
        timeoutPhase = try stored.decodeIfPresent(String.self, forKey: .timeoutPhase)
        cancellationCause = try stored.decodeIfPresent(String.self, forKey: .cancellationCause)
        sessionDriver = try stored.decodeIfPresent(String.self, forKey: .sessionDriver)
        sessionDriverVersion = try stored.decodeIfPresent(String.self, forKey: .sessionDriverVersion)
        sessionDriverFingerprint = try stored.decodeIfPresent(
            String.self, forKey: .sessionDriverFingerprint)
        sessionCurrentTurn = try stored.decodeIfPresent(Int.self, forKey: .sessionCurrentTurn)
        sessionLastSuccessfulTurn = try stored.decodeIfPresent(
            Int.self, forKey: .sessionLastSuccessfulTurn)
        sessionInputTransfer = try stored.decodeIfPresent(String.self, forKey: .sessionInputTransfer)
        captureState = try stored.decodeIfPresent(String.self, forKey: .captureState)
        captureDetail = try stored.decodeIfPresent(String.self, forKey: .captureDetail)
        // `decodeIfPresent` and nothing else. An absent key is `nil`, never
        // zero and never a defaulted `not_reported` — collapsing those would
        // turn every pre-feature record into an assertion nobody made.
        usageSource = try stored.decodeIfPresent(String.self, forKey: .usageSource)
        usagePromptTokens = try stored.decodeIfPresent(Int.self, forKey: .usagePromptTokens)
        usageCompletionTokens = try stored.decodeIfPresent(Int.self,
                                                           forKey: .usageCompletionTokens)
        usageTotalTokens = try stored.decodeIfPresent(Int.self, forKey: .usageTotalTokens)
        standingProse = try stored.decodeIfPresent(String.self, forKey: .standingProse)
        standingBytes = try stored.decodeIfPresent(Int.self, forKey: .standingBytes)
        standingCarrierPath = try stored.decodeIfPresent(String.self, forKey: .standingCarrierPath)
        standingCarrierDevice = try stored.decodeIfPresent(UInt64.self,
                                                           forKey: .standingCarrierDevice)
        standingCarrierInode = try stored.decodeIfPresent(UInt64.self,
                                                          forKey: .standingCarrierInode)
        // Read as STRINGS, exactly as the cause fields are. A spelling outside
        // the vocabulary leaves the fact absent rather than failing the whole
        // decode: a record whose carrier word this build does not know is still
        // a record whose ending a caller is entitled to read.
        standingOffered = try stored.decodeIfPresent(String.self, forKey: .standingOffered)
        standingCleanup = try stored.decodeIfPresent(String.self, forKey: .standingCleanup)
        // ABSENT is the ordinary answer and not a gap to fill in: every record
        // this build's predecessors wrote has none, and so does every dispatch
        // to a row that declares no continuation mechanism. `follow_up` refuses
        // such a record by name rather than guessing at an issuer for it.
        continuation = try stored.decodeIfPresent(ContinuationEvidence.self,
                                                  forKey: .continuation)
        // `decodeIfPresent`, at EVERY version, and that is the whole
        // compatibility contract for this field. A record sealed before the
        // capture existed has no handle and never will; demanding one of those
        // bytes would refuse every dispatch on every disk that predates it.
        continuationHandle = try stored.decodeIfPresent(String.self,
                                                        forKey: .continuationHandle)
        // Same contract, same reason, and the direction that matters most: a
        // record sealed before this field existed reported nothing, and
        // demanding a list of those bytes would refuse every dispatch on disk.
        deliverables = try stored.decodeIfPresent([WorkerDeclaration.Deliverable].self,
                                                  forKey: .deliverables)
        // Same contract, same reason: a record sealed before an effort could be
        // named has none, and demanding one would refuse every record on disk.
        effort = try stored.decodeIfPresent(String.self, forKey: .effort)
        // Same contract, same reason once more.
        toolServers = try stored.decodeIfPresent([String].self, forKey: .toolServers)
        // Same contract once more, and the direction that matters: every record
        // on disk today has no such key, and demanding one would refuse them all.
        toolServerEnvironments = try stored.decodeIfPresent(
            [String: [String: String]].self, forKey: .toolServerEnvironments)
        // Read as STRINGS, exactly as the cause fields are, and validated in
        // `record()` — the two absences mean different things and only the
        // version can tell them apart, which is a judgement and not a decode.
        route = try stored.decodeIfPresent(String.self, forKey: .route)
        routeRow = try stored.decodeIfPresent(String.self, forKey: .routeRow)
        routeModel = try stored.decodeIfPresent(String.self, forKey: .routeModel)
        // The teardown family, all `decodeIfPresent` with the truthful
        // defaults: absence is HISTORY — a record from before this slice, or a
        // dispatch that declared nothing — and history decodes to undeclared,
        // never provably spawned, no fact. Never to a decode refusal and never
        // to an invented declaration.
        provisioned = try stored.decodeIfPresent(Bool.self, forKey: .provisioned) ?? false
        everSpawned = try stored.decodeIfPresent(Bool.self, forKey: .everSpawned) ?? false
        teardownArgv = try stored.decodeIfPresent([String].self, forKey: .teardownArgv)
        teardownEndings = try stored.decodeIfPresent([String].self, forKey: .teardownEndings)
        teardownStarted = try stored.decodeIfPresent(Bool.self, forKey: .teardownStarted)
        teardownHookExit = try stored.decodeIfPresent(Int32.self, forKey: .teardownHookExit)
        teardownHookDeadlineExpired = try stored.decodeIfPresent(
            Bool.self, forKey: .teardownHookDeadlineExpired)
        teardownHookDiagnostics = try stored.decodeIfPresent(
            String.self, forKey: .teardownHookDiagnostics)
        teardownHookFault = try stored.decodeIfPresent(String.self, forKey: .teardownHookFault)
        teardownReclaim = try stored.decodeIfPresent(String.self, forKey: .teardownReclaim)
        // The detachment family, `decodeIfPresent` at EVERY version and with no
        // gate at all. Unlike the snapshot revision there is no version at which
        // absence could be damage: a record that names no attachment was written
        // by a build whose workers all died with it, and `attached` is not a
        // default standing in for an answer — it is the answer.
        attachment = try stored.decodeIfPresent(String.self, forKey: .attachment)
        workerPID = try stored.decodeIfPresent(pid_t.self, forKey: .workerPID)
        workerStartedSeconds = try stored.decodeIfPresent(Int64.self,
                                                          forKey: .workerStartedSeconds)
        workerStartedMicroseconds = try stored.decodeIfPresent(
            Int64.self, forKey: .workerStartedMicroseconds)
        workerGroup = try stored.decodeIfPresent(pid_t.self, forKey: .workerGroup)
        deadlineUnixSeconds = try stored.decodeIfPresent(Int.self, forKey: .deadlineUnixSeconds)
        verdictRule = try stored.decodeIfPresent(String.self, forKey: .verdictRule)
        outputKind = try stored.decodeIfPresent(String.self, forKey: .outputKind)
        declarationToken = try stored.decodeIfPresent(String.self, forKey: .declarationToken)
        credentialReference = try stored.decodeIfPresent(String.self, forKey: .credentialReference)
        // **The version gates the DEMAND and never the contradiction**, the one
        // rule this decoder exists for.
        //
        // ```
        //   version <  versionThatCarriesASnapshotRevision   absent is HISTORY
        //   version >= versionThatCarriesASnapshotRevision   absent is DAMAGE
        // ```
        //
        // REQUIRED at or above the version, exactly as `id`, `backend`, `task`
        // and `state` are: a record whose version says it names the snapshot
        // that authorised it, and names none, is a partial write or an older
        // binary re-installing bytes it did not understand. Refused, never
        // defaulted — a defaulted revision is a claim about which configuration
        // admitted a dispatch, invented by its reader.
        //
        // Below the version, absence proves only that the writer had nothing to
        // write, and every dispatch already on every user's disk is one of
        // those. `Stored` is hand-decoded for precisely this: a new required
        // field with no version gate makes an upgrade unreadable.
        configurationSnapshotRevision =
            version >= DispatchRecord.versionThatCarriesASnapshotRevision
                ? try stored.decode(String.self, forKey: .configurationSnapshotRevision)
                : try stored.decodeIfPresent(String.self,
                                             forKey: .configurationSnapshotRevision)
        roleName = try stored.decodeIfPresent(String.self, forKey: .roleName)
        roleDigest = try stored.decodeIfPresent(String.self, forKey: .roleDigest)
        roleOrigin = try stored.decodeIfPresent(String.self, forKey: .roleOrigin)
    }

    /// Rebuild, refusing anything that contradicts itself. A stored state and
    /// a stored verdict that disagree cannot both be believed, and quietly
    /// preferring one turns a damaged record into a plausible lie.
    func record() throws -> DispatchRecord {
        let workspace = workspacePath.flatMap { path -> ResolvedWorkspace? in
            guard let device = workspaceDevice, let inode = workspaceInode else { return nil }
            return ResolvedWorkspace(path: path,
                                     identity: FileIdentity(device: device, inode: inode))
        }
        let rebuilt = DispatchRecord(id: DispatchID(value: id), backend: backend,
                                     task: task, workspace: workspace,
                                     effort: effort,
                                     toolServers: (toolServers ?? []).map { name in
                                         ToolServerRequest(
                                             name: name,
                                             environment: toolServerEnvironments?[name] ?? [:])
                                     },
                                     provisioned: provisioned,
                                     teardown: teardownDeclaration,
                                     lineage: lineage,
                                     // Put back what was WRITTEN, and nothing
                                     // for a record that names no snapshot.
                                     // Re-deriving here from the configuration
                                     // this process is holding would answer a
                                     // question about the past with a fact
                                     // about the present.
                                     configurationSnapshotRevision:
                                         configurationSnapshotRevision,
                                     // A role is put back only when all three
                                     // fields are there and the origin is one
                                     // this build knows. Two of three is a
                                     // partial write, and a provenance built
                                     // from part of one would name a template
                                     // nobody can check.
                                     role: roleProvenance,
                                     intent: intent,
                                     tags: tags ?? [],
                                     origin: origin)
        let usage = try usageEvidence()

        // The cause, before anything else about the ending is believed. A
        // `timed_out` that does not say which bound and a `cancelled` that does
        // not say whose are two facts wearing one word, and the matrix says
        // UNREPRESENTABLE rather than unrendered — so the rule lives here,
        // where recovery, a second process and a later build all arrive holding
        // nothing but the file. It is the same discipline as the state-versus-
        // verdict check below: reading past a contradiction is how damage
        // becomes a plausible lie.
        let cause: TerminalCause?
        do {
            cause = try TerminalCause.decoded(state: state, version: version,
                                              timeoutLimit: timeoutLimit,
                                              timeoutPhase: timeoutPhase,
                                              cancellationCause: cancellationCause)
        } catch {
            throw DispatchRecordFault.cannotRead("\(id): \(error.reason)")
        }

        // The route, on the same rule and by the same authority the cause is
        // read under: **`version` gates the DEMAND and never the
        // contradiction.**
        //
        // ```
        //   version <  versionThatCarriesAModelRoute   absent is HISTORY
        //   version >= versionThatCarriesAModelRoute   absent is DAMAGE
        // ```
        //
        // A partial write, an older binary re-installing a record it did not
        // understand, two binaries sharing a records root — every one of them
        // produces a record whose version says it should carry a route and does
        // not. Refused, never quietly downgraded into "no model": that
        // downgrade is what makes damage into a plausible lie. And a word
        // outside the vocabulary is refused at any version, because nothing
        // ever wrote one.
        let route: DispatchRoute
        if let word = self.route {
            guard let read = DispatchRoute(storedWord: word, row: routeRow, model: routeModel)
            else {
                throw DispatchRecordFault.cannotRead(
                    "\(id) is recorded with a route this build cannot read: \(word)")
            }
            route = read
        } else if version >= DispatchRoute.versionThatCarriesAModelRoute {
            throw DispatchRecordFault.cannotRead("""
                \(id) is recorded at version \(version), which carries the route its dispatch \
                took, and carries none
                """)
        } else {
            // Written before routes were recorded. That is all its absence
            // proves, and it licenses re-derivation under the PRE-SLICE grammar
            // rather than a guess at which route ran.
            route = .unrecorded
        }

        guard let verdictState, let verdictStrength else {
            // Enumerated, not "anything non-terminal". Naming `running` alone
            // rejected exactly the queued record ADR 021 clause 4 exists to
            // preserve — but the opposite mistake is worse: a state this build
            // cannot reconstruct would come back as whatever the rebuild
            // happens to start as, silently. A record cowork cannot rebuild
            // faithfully is one it must refuse to rebuild at all.
            switch state {
            case .queued: return restoring(rebuilt, route: route, usage: usage)
            // A live conversation between turns, rebuilt as itself. It is not
            // resolved into `running`: a reader that did so would report a
            // worker waiting for a person as one that is working, which is the
            // exact distinction the state exists to carry.
            case .awaitingInput:
                return restoring(rebuilt.restored(state: .awaitingInput), route: route,
                                 usage: usage)
            // Rebuilt as itself and never resolved into `queued` or `running`.
            // A record caught mid-launch may mean nothing was spawned, a worker
            // is running, or one has already finished, and reading it as either
            // neighbour would decide, on no evidence, whether a live process is
            // being left unmanaged (ADR 018 clause 14).
            case .launching: return restoring(rebuilt.launching(), route: route, usage: usage)
            case .running: return restoring(rebuilt.started(), route: route, usage: usage)
            default:
                throw DispatchRecordFault.cannotRead(
                    "\(id) is recorded \(state.rawValue) with no verdict")
            }
        }
        guard state == verdictState else {
            throw DispatchRecordFault.cannotRead(
                "\(id) is recorded \(state.rawValue) but its verdict says \(verdictState.rawValue)")
        }
        return restoring(rebuilt.settled(as: Verdict(state: verdictState,
                                                     diagnostics: verdictDiagnostics ?? [],
                                                     strength: verdictStrength,
                                                     cause: cause),
                                         with: output),
                         route: route, usage: usage)
    }

    /// The conversation these bytes describe, or `nil` for the one-shot
    /// dispatch that never held one.
    ///
    /// A stored driver whose identifier this build has never reviewed is still
    /// rebuilt, from the identifier, version and fingerprint that were written
    /// down. Refusing it would make a record unreadable for the one reason the
    /// frozen fingerprint exists to survive — and a reader that cannot SUPPLY a
    /// driver can still say truthfully which one was frozen.
    private var conversation: LiveSession? {
        guard let sessionDriver, let sessionDriverVersion else { return nil }
        let driver = sessionDriverFingerprint.map {
            SessionDriver(identifier: sessionDriver, version: sessionDriverVersion,
                          fingerprint: $0)
        } ?? SessionDriver(
            identifier: sessionDriver, version: sessionDriverVersion,
            // A record that stored no fingerprint. This build can supply one
            // only for a driver it has REVIEWED — its own protocol facts are
            // what a fingerprint is over, and it holds none for an identifier
            // it has never seen. Recomputing one from a grammar that belongs to
            // a different driver is what the shared grammar used to do, and it
            // would state one driver's wire format for another's.
            fingerprint: SessionDriver.named(sessionDriver)?.fingerprint
                ?? SessionDriver.fingerprintNotRecorded)
        return LiveSession(
            driver: driver,
            currentTurn: sessionCurrentTurn ?? 1,
            lastSuccessfulTurn: sessionLastSuccessfulTurn,
            inputTransfer: sessionInputTransfer.flatMap { InputTransfer(rawValue: $0) })
    }

    /// The worker these bytes name, or `nil` unless every part of it is there.
    ///
    /// ALL FOUR or none. A pid rebuilt without its start time would be an
    /// identity a later cowork could act on and must not — signalling or
    /// adopting on the number alone is the reuse hazard the pair exists to
    /// remove — so a partial write leaves no worker rather than half of one.
    private var recordedWorker: RecordedWorker? {
        guard let workerPID, let workerStartedSeconds, let workerStartedMicroseconds,
              let workerGroup else { return nil }
        return RecordedWorker(
            pid: workerPID,
            started: ProcessStartTime(seconds: workerStartedSeconds,
                                      microseconds: workerStartedMicroseconds),
            group: workerGroup)
    }

    /// Put back what was stored, LAST — after the transitions that rebuild the
    /// record's shape. Those transitions derive a settlement from whether an
    /// ending arrived with its output, which is the right rule for a live
    /// ending and the wrong one here: a settlement that was written down is a
    /// fact, and recomputing it would silently discard the answer a guardian
    /// settled after the ending.
    private func restoring(_ record: DispatchRecord,
                           route: DispatchRoute,
                           usage: UsageEvidence?) -> DispatchRecord {
        record.carrying(route: route)
            .carrying(everSpawned: everSpawned, teardownFact: teardownFact)
            .carrying(generation: Generation(value: generation), containment: containment,
                      sawEOF: sawEOF, settlement: settlement,
                      owner: owner.map { Epoch(value: $0) })
            .carrying(session: conversation)
            // Put back what was written, and NOTHING for a record that carries
            // no capture at all. A rebuild that supplied `active` here would
            // hand every pre-capture record on a user's disk a running capture
            // for a dispatch that ended long ago.
            .carrying(capture: CaptureState.restored(state: captureState, detail: captureDetail))
            // How the worker was held, and — only if all four keys are there —
            // which worker. A word this build has never heard of reads as
            // `attached`, because the alternative is worse: a record whose
            // attachment could not be understood must not send a later cowork
            // hunting a pid on the strength of a word it cannot read.
            .carrying(attachment: WorkerAttachment.named(attachment ?? "") ?? .attached,
                      worker: recordedWorker, deadline: deadlineUnixSeconds,
                      // A word this build cannot read leaves NOTHING rather than
                      // a guess. An adopted run whose rule is unreadable falls
                      // back to the exit code, which is the same answer as a
                      // record that named no rule — and a rule invented here
                      // would judge a worker by a contract nobody wrote.
                      verdictRule: verdictRule.flatMap(Descriptor.VerdictRule.init(rawValue:)),
                      outputKind: outputKind.flatMap(Descriptor.Output.init(rawValue:)),
                      declarationToken: declarationToken,
                      credentialReference: credentialReference)
            // Put back what was written, and NOTHING for a record that carries
            // no usage keys at all. A rebuild that supplied `not_reported` here
            // would hand every pre-feature record an observation nobody made.
            .carrying(usage: usage)
            .carrying(standing: standingEvidence)
            .carrying(continuation: continuation)
            // And the handle the run issued, put back exactly as written —
            // NOTHING for the records that predate the capture, which is what
            // sends `ContinuationHandle.read` to their transcripts instead.
            .carrying(continuationHandle: continuationHandle)
            // And what it reported producing, put back exactly as written —
            // EMPTY for the records that predate the field, which is both "this
            // worker produced nothing" and "nobody asked". They are deliberately
            // not told apart: no record could have carried one.
            .carrying(deliverables: deliverables ?? [])
    }

    /// A durable lineage exists only when the writer recorded both of its
    /// facts. A partial or absent pair is not a license for a later process to
    /// reconstruct an identity it did not observe.
    private var lineage: Lineage? {
        guard let parent, let root else { return nil }
        return Lineage(parent: parent, root: root)
    }

    /// Usage these bytes declare, or `nil` when no observation was recorded.
    ///
    /// The source word is the gate: without it there is no observation, and a
    /// count sitting alone would be damage rather than evidence. Counts that
    /// failed to decode as integers stay absent — they were not read.
    private func usageEvidence() throws -> UsageEvidence? {
        let counts = [usagePromptTokens, usageCompletionTokens, usageTotalTokens]
        guard let usageSource else {
            guard counts.allSatisfy({ $0 == nil }) else {
                throw DispatchRecordFault.cannotRead(
                    "\(id) carries usage counts without the source that attests them")
            }
            return nil
        }
        guard let source = UsageEvidence.Source(rawValue: usageSource) else {
            throw DispatchRecordFault.cannotRead(
                "\(id) is recorded with a usage source this build cannot read: \(usageSource)")
        }
        let hasCount = counts.contains { $0 != nil }
        guard source == .endpointUsageObject || !hasCount else {
            throw DispatchRecordFault.cannotRead(
                "\(id) carries usage counts with source \(usageSource), which reports none")
        }
        guard source != .endpointUsageObject || hasCount else {
            throw DispatchRecordFault.cannotRead(
                "\(id) records endpoint.usage_object without a count it could attest")
        }
        return UsageEvidence(source: source,
                             promptTokens: usagePromptTokens,
                             completionTokens: usageCompletionTokens,
                             totalTokens: usageTotalTokens)
    }

    /// The teardown these bytes declare, or `nil` for the dispatch that
    /// declared none — which is the opt-out, not a gap.
    ///
    /// An ending word this build does not know is dropped rather than failing
    /// the decode, the `standingOffered` precedent — and the drop narrows the
    /// set, which is the accepted R7 skew: toward a directory kept, never
    /// toward a wrong delete. An absent endings list beside a present argv is
    /// read as the ADR 027 clause 4 default, the floor every declaration has.
    /// Which template composed this dispatch, or `nil` for one nobody started
    /// through a role tool.
    ///
    /// ALL THREE FIELDS, or none. Two of three is a partial write, and a
    /// provenance rebuilt from part of one would name a template with a digest
    /// nobody could check it against — a claim about the past invented by its
    /// reader. An origin word this build does not know is the same case: the
    /// record says a role composed it and cannot say whose, so nothing is
    /// claimed rather than a wrong namespace guessed at.
    private var roleProvenance: RoleProvenance? {
        guard let roleName, let roleDigest, let roleOrigin,
              let origin = Role.Origin(rawValue: roleOrigin) else { return nil }
        return RoleProvenance(name: roleName, digest: roleDigest, origin: origin)
    }

    private var teardownDeclaration: TeardownDeclaration? {
        guard let teardownArgv else { return nil }
        guard let teardownEndings else { return TeardownDeclaration(argv: teardownArgv) }
        return TeardownDeclaration(
            argv: teardownArgv,
            endings: Set(teardownEndings.compactMap { DispatchState(rawValue: $0) }))
    }

    /// The two-stage fact these bytes record, or `nil` for a dispatch nothing
    /// has happened about — a gate that held writes no fact.
    ///
    /// The hook stage is keyed off the two fields the writer ALWAYS stores
    /// with one, never off the exit: a hook the deadline killed has no exit,
    /// and reading that as "no hook ran" would lose the kill.
    private var teardownFact: TeardownFact? {
        let hook: TeardownFact.Hook?
        if teardownHookDeadlineExpired != nil || teardownHookDiagnostics != nil
            || teardownHookFault != nil {
            hook = TeardownFact.Hook(
                exit: teardownHookExit,
                deadlineExpired: teardownHookDeadlineExpired ?? false,
                diagnostics: teardownHookDiagnostics ?? "",
                fault: teardownHookFault.flatMap { TeardownFact.Hook.Fault(rawValue: $0) })
        } else {
            hook = nil
        }
        let reclaim = teardownReclaim.flatMap { TeardownFact.Reclaim(rawValue: $0) }
        // Stage zero makes the fact exist on its own: a record that says only
        // "this began" is exactly the window the started stage was added to
        // close, and folding it away would restore the ambiguity. A fact
        // carrying a stage but no `teardownStarted` came from a writer before
        // the field and DID begin — the truthful default, the family's rule.
        guard teardownStarted == true || hook != nil || reclaim != nil else { return nil }
        return TeardownFact(started: teardownStarted ?? true, hook: hook, reclaim: reclaim)
    }

    /// The standing prose these bytes describe, or `nil` for a dispatch nobody
    /// handed any.
    ///
    /// The prose is what makes the fact exist at all: a record naming a carrier
    /// and no prose is one this build cannot rebuild faithfully, and inventing
    /// an empty rule for it would be worse than reporting none.
    private var standingEvidence: StandingEvidence? {
        guard let standingProse else { return nil }
        // Both halves of the identity or NEITHER. A path with no identity would
        // let a later station unlink whatever now answers to that name.
        let claim = standingCarrierPath.flatMap { path -> StandingEvidence.Claim? in
            guard let device = standingCarrierDevice, let inode = standingCarrierInode
            else { return nil }
            return StandingEvidence.Claim(
                path: path, identity: FileIdentity(device: device, inode: inode))
        }
        return StandingEvidence(
            prose: standingProse,
            // An absent count is the prose's own size rather than zero: the two
            // cannot disagree, and zero would report a caller who supplied
            // bytes as one who supplied none.
            requestedBytes: standingBytes ?? standingProse.utf8.count,
            claim: claim,
            carriage: standingOffered.flatMap { StandingEvidence.Carriage(rawValue: $0) },
            cleanup: standingCleanup.flatMap { StandingEvidence.Cleanup(rawValue: $0) })
    }
}
