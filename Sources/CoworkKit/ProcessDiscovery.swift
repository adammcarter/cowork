import Darwin
import Foundation

/// When a process was born, to the microsecond the kernel keeps.
///
/// It exists because a pid is a number the kernel reuses, and the start time is
/// what tells this dispatch's recorded worker apart from whatever process wears
/// that number later (ADR 022 clause 8). Two fields rather than a `Date`,
/// because the comparison must be exact: these are the kernel's own
/// `pbi_start_tvsec`/`pbi_start_tvusec`, and equality of the raw pair is the
/// identity check itself.
public struct ProcessStartTime: Equatable, Sendable {
    public let seconds: Int64
    public let microseconds: Int64

    public init(seconds: Int64, microseconds: Int64) {
        self.seconds = seconds
        self.microseconds = microseconds
    }
}

/// What the kernel can say about one live process, beyond its number.
public struct ProcessIdentity: Equatable, Sendable {
    public let started: ProcessStartTime
    public let group: pid_t
    public let parent: pid_t

    public init(started: ProcessStartTime, group: pid_t, parent: pid_t) {
        self.started = started
        self.group = group
        self.parent = parent
    }
}

/// What reading a process's exec-time environment mark produced.
///
/// Three cases, because two would lie. "No mark" and "cowork could not read the
/// arguments at all" are different facts: the first clears a process, the
/// second says nothing about it — and ADR 022 clause 11 is explicit that an
/// unreadable environment is a process the search may simply not see, never one
/// it has cleared.
public enum MarkReading: Equatable, Sendable {
    /// The process carries cowork's mark, for this dispatch id.
    case marked(DispatchID)
    /// The arguments were read and no mark is in them.
    case unmarked
    /// The arguments could not be read — a scrubbed environment, a permission
    /// refusal, or a process gone mid-read.
    case unreadable
}

/// One (pid, start_time) pair as the guardian wrote it down at spawn.
///
/// The ledger of ADR 022 clause 7. The start time travels with the pid because
/// the pid alone is worthless by the time anybody reads the ledger back: the
/// number may have been freed and reissued, and signalling it on record alone
/// is exactly the damage clause 8 exists to prevent.
public struct SpawnLedgerEntry: Equatable, Sendable {
    public let pid: pid_t
    public let started: ProcessStartTime

    public init(pid: pid_t, started: ProcessStartTime) {
        self.pid = pid
        self.started = started
    }
}

/// The kernel calls survivor discovery is made of, behind something a test can
/// drive — the same shape, and for the same reasons, as `ProcessControl`.
///
/// It is deliberately four verbs and no policy. Which processes count as this
/// dispatch's, when a rescan is owed, and what the verdict is belong to
/// `ContainmentVerifier`; this only observes and delivers.
///
/// **The liveness contract is `identity(of:)`, and never `kill(pid, 0)`.** A
/// signal-zero probe reports an un-reaped zombie as alive, and the survey runs
/// precisely while the dispatch's own leader is a deliberate zombie — judged by
/// signal-zero, every dispatch would false-fault on its own corpse. `nil` from
/// `identity(of:)` means gone: exited, reaped, or an un-reaped corpse that is
/// nobody's survivor.
public protocol ProcessDiscovery: Sendable {
    /// Every pid alive right now, freshly asked of the kernel. A survey that
    /// re-reads an earlier answer instead of calling this again is judging the
    /// world by a stale list, which is how a process born between scans gets
    /// cleared without being seen.
    func livePIDs() async throws -> [pid_t]
    /// This process's identity, or `nil` for one that is gone — see the
    /// liveness contract above.
    func identity(of pid: pid_t) -> ProcessIdentity?
    /// Whether this process carries cowork's exec-time mark, read via
    /// `KERN_PROCARGS2`.
    func mark(of pid: pid_t) -> MarkReading
    /// Signal one process whose identity has just been verified. Individual by
    /// design (ADR 022 clause 8): a group signal here would trust group
    /// ownership the caller has already decided is uncertain.
    func signalIdentified(_ pid: pid_t, _ signal: Int32) -> Int32
}

/// The survey of ADR 022 clauses 7, 8, 10 and 11: scan, identity-check,
/// signal, rescan fresh, verdict.
///
/// Owned by the guardian and run between the group kill and the reap, while
/// the un-reaped leader still reserves the group identifier. The verdict is
/// `clean` only when the declared mechanisms ran and found no verified
/// survivor; a verified survivor that remains, or a required action that
/// failed, is `fault`.
public struct ContainmentVerifier: Sendable {
    public let discovery: any ProcessDiscovery
    /// The exact dispatch id a mark must equal. Exact, never a prefix or a
    /// substring: two live dispatches are told apart by nothing else.
    public let dispatch: DispatchID
    /// The process group this dispatch's workers were started in.
    public let group: pid_t
    /// Every (pid, start_time) the guardian recorded at spawn.
    public let ledger: [SpawnLedgerEntry]

    public init(discovery: any ProcessDiscovery, dispatch: DispatchID,
                group: pid_t, ledger: [SpawnLedgerEntry]) {
        self.discovery = discovery
        self.dispatch = dispatch
        self.group = group
        self.ledger = ledger
    }

    /// Run the survey and say what can be claimed.
    ///
    /// BUILDER: skeleton only — the behaviour is deliberately absent. It
    /// answers `unchecked`, which is the one verdict that never lies about a
    /// search nobody performed. The red tests in `ContainmentVerifierTests`
    /// state the contract: union of mark, ledger and group; identity-check
    /// before any signal; a FULL fresh rescan, never the first list re-read;
    /// a bounded rescan retry (~100ms total) for kill-to-ESRCH latency; a
    /// zombie is not a survivor; a throwing discovery is `fault`.
    public func survey() async -> Containment {
        .unchecked
    }
}

/// The real one: `proc_listallpids`, `proc_pidinfo(PROC_PIDTBSDINFO)` and
/// `sysctl KERN_PROCARGS2`.
///
/// BUILDER: skeleton only — every answer below is deliberately the one that
/// cannot produce a false `clean`. A scan that throws makes any wired survey
/// conclude `fault`, which errs toward a fault nobody earned and never toward
/// a clean nobody established (ADR 001 clause 7). Replace each body with the
/// named syscall, and verify the zombie semantics of `proc_pidinfo`
/// empirically before wiring — the no-false-fault property of every dispatch
/// hangs on an un-reaped leader reading as gone.
public struct RealProcessDiscovery: ProcessDiscovery {
    /// The skeleton has no eyes yet, and says so rather than answering.
    public struct Unbuilt: Error, Sendable {}

    public init() {}

    public func livePIDs() async throws -> [pid_t] {
        throw Unbuilt()
    }

    public func identity(of pid: pid_t) -> ProcessIdentity? {
        nil
    }

    public func mark(of pid: pid_t) -> MarkReading {
        .unreadable
    }

    public func signalIdentified(_ pid: pid_t, _ signal: Int32) -> Int32 {
        -1
    }
}
