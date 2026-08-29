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
public struct ProcessStartTime: Equatable, Sendable, Codable {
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

//: @use-case:dispatch.containment.every_cli_ending_is_surveyed_and_clean_is_earned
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

    /// How many fresh rescans a signalled survivor is granted before it is a
    /// `fault`. A COUNT of scans rather than a wall-clock deadline, and with
    /// no sleep between them, both deliberately.
    ///
    /// The count: a clock bound makes the VERDICT depend on how starved the
    /// scheduler is — a kill that worked would read as a fault purely because
    /// the machine was busy between two looks.
    ///
    /// The absence of a pause: kill-to-gone was measured before this was
    /// written (2026-08-11, ten trials, `/bin/sleep` children) at 17–53
    /// MICROSECONDS — `proc_pidinfo` stops answering for a SIGKILLed process
    /// three orders of magnitude faster than one fresh full scan costs to
    /// perform. The scans themselves are the pacing, and they scale with the
    /// machine: a loaded box scans slower, which grants a dying process
    /// exactly the extra time the load is costing it. A sleep here would add
    /// nothing to the real world and would hand the guardian's conclude to
    /// the scheduler's worst case.
    private static let rescans = 6

    /// Run the survey and say what can be claimed.
    ///
    /// Scan, identity-check, signal, rescan FRESH, verdict. Every pass calls
    /// `livePIDs()` again rather than re-reading an earlier answer — a process
    /// born between two scans must be seen by the second one, or the stale
    /// list clears a survivor nobody looked at (the R2 lie). The retry is
    /// bounded: a survivor that outlives the bound is `fault`, not a vigil.
    public func survey() async -> Containment {
        // Signalled once each. Re-signalling a survivor buys nothing — the
        // signal was SIGKILL — and the rescan is what decides whether it took.
        var signalled: Set<pid_t> = []
        var remaining = Self.rescans
        do {
            while true {
                let survivors = try await verifiedSurvivors()
                if survivors.isEmpty { return .clean }
                for pid in survivors where !signalled.contains(pid) {
                    _ = discovery.signalIdentified(pid, SIGKILL)
                    signalled.insert(pid)
                }
                // An identified process that remains alive once the rescans
                // are spent is exactly clause 10's fault. The conclusion
                // arrives either way: nothing here waits on a survivor's
                // goodwill.
                guard remaining > 0 else { return .fault }
                remaining -= 1
            }
        } catch {
            // A required containment action failed — the search could not
            // look, so it must not report that looking found nothing.
            return .fault
        }
    }

    /// One fresh full scan, reduced to the live processes the union identifies
    /// as this dispatch's. Identity is read before anything else per pid, so
    /// no recorded number is ever signalled ahead of its identity check
    /// (ADR 022 clause 8) — and a pid with no identity is gone, zombies
    /// included, whatever list it still appears on.
    private func verifiedSurvivors() async throws -> [pid_t] {
        var survivors: [pid_t] = []
        for pid in try await discovery.livePIDs() {
            guard let identity = discovery.identity(of: pid) else { continue }
            guard isThisDispatchs(pid, identity) else { continue }
            survivors.append(pid)
        }
        return survivors
    }

    /// The union of ADR 022 clause 7, and the refusals of clauses 8 and 11.
    ///
    /// A pid is this dispatch's when its mark equals the EXACT dispatch id,
    /// when a ledger entry matches on pid AND start time, or when its group is
    /// the dispatch's group. Nothing else — an unreadable stranger outside all
    /// three is a process the search may simply not see, and suspicion is not
    /// identification, so it is never signalled either.
    private func isThisDispatchs(_ pid: pid_t, _ identity: ProcessIdentity) -> Bool {
        if case let .marked(id) = discovery.mark(of: pid), id == dispatch { return true }
        // Both halves of the pair. The pid alone is worthless by now: a
        // changed start time means the number was freed and reissued, and its
        // new owner is not killed on the strength of the number.
        if ledger.contains(where: { $0.pid == pid && $0.started == identity.started }) {
            return true
        }
        return identity.group == group
    }
}
//: @use-case:end dispatch.containment.every_cli_ending_is_surveyed_and_clean_is_earned

/// The real one: `proc_listallpids`, `proc_pidinfo(PROC_PIDTBSDINFO)` and
/// `sysctl KERN_PROCARGS2`.
///
/// The zombie semantics were verified empirically before this was wired
/// (2026-08-11, this machine): `proc_pidinfo(PROC_PIDTBSDINFO)` FAILS for an
/// un-reaped zombie — it returns 0 with `errno == ESRCH` — while the corpse
/// still appears in `proc_listallpids` and still answers `kill(pid, 0)` with
/// success. So the liveness contract on the protocol holds through this seam
/// with no extra work: a corpse has no identity, and the survey that runs
/// while the dispatch's own leader is a deliberate zombie reads it as gone.
public struct RealProcessDiscovery: ProcessDiscovery {
    /// The kernel would not answer the scan. Carried out as a throw because a
    /// survey that could not look must conclude `fault`, never a clean nobody
    /// earned (ADR 001 clause 7).
    public struct ScanFailed: Error, Sendable {
        public let errno: Int32
    }

    public init() {}

    public func livePIDs() async throws -> [pid_t] {
        // `proc_listallpids` answers with a COUNT of pids, measured in the
        // pre-wiring scratch: indexing the buffer by its return value lands
        // inside it, and a staged zombie was found at one of those indices.
        let expected = proc_listallpids(nil, 0)
        guard expected > 0 else { throw ScanFailed(errno: errno) }
        // Headroom over the probe, for processes born between the size ask
        // and the read. A table that outgrows even that fails the scan loudly
        // rather than returning a truncated world as though it were whole.
        var pids = [pid_t](repeating: 0, count: Int(expected) * 2 + 16)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { throw ScanFailed(errno: errno) }
        // Zero entries are padding, not processes.
        return pids[0..<Int(filled)].filter { $0 > 0 }
    }

    public func identity(of pid: pid_t) -> ProcessIdentity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        // A short read is no read: an identity assembled from half a struct
        // would carry a start time nobody reported.
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        // Measured unreachable — the call above already fails for a zombie —
        // and kept because it can only err in the safe direction: a corpse
        // reported as gone is nobody's survivor, on any OS release.
        guard info.pbi_status != UInt32(SZOMB) else { return nil }
        return ProcessIdentity(
            started: ProcessStartTime(seconds: Int64(info.pbi_start_tvsec),
                                      microseconds: Int64(info.pbi_start_tvusec)),
            group: RealDispatchOriginProcessTable.processID(for: info.pbi_pgid),
            parent: RealDispatchOriginProcessTable.processID(for: info.pbi_ppid))
    }

    public func mark(of pid: pid_t) -> MarkReading {
        // KERN_PROCARGS2: a 4-byte argc, the exec path, then NUL-separated
        // argument and environment strings. The mark is an environment entry,
        // found by scanning every token for the reserved key — the exec path
        // and arguments cannot collide with it short of a process putting the
        // literal `KEY=value` in its own argv, which is the same user marking
        // their own process (ADR 002).
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var length = 0
        guard sysctl(&mib, 3, nil, &length, nil, 0) == 0,
              length > MemoryLayout<Int32>.size else {
            // A scrubbed environment, a permission refusal, or a process gone
            // mid-read. `.unreadable`, never `.unmarked`: clause 11 says an
            // unreadable process is one the search may not see, not one it
            // has cleared.
            return .unreadable
        }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 3, &buffer, &length, nil, 0) == 0 else { return .unreadable }

        // The second call may shrink `length`. A reply too short to hold even
        // the leading argc is malformed, and a malformed reply is a process
        // this search could not read — `.unreadable`, never a trap.
        let end = min(length, buffer.count)
        guard end > MemoryLayout<Int32>.size else { return .unreadable }

        let key = Array("\(ChildEnvironment.dispatchMark)=".utf8)
        let tokens = buffer[MemoryLayout<Int32>.size..<end].split(separator: 0)
        for token in tokens where token.starts(with: key) {
            // The WHOLE value: the verifier's match is exact, so what travels
            // out of here is everything after the `=`, never a prefix of it.
            return .marked(DispatchID(value: String(decoding: token.dropFirst(key.count),
                                                    as: UTF8.self)))
        }
        return .unmarked
    }

    public func signalIdentified(_ pid: pid_t, _ signal: Int32) -> Int32 {
        // `kill`, individual and immediate: the caller has just verified this
        // identity, and a group signal here would trust group ownership the
        // caller already decided is uncertain (ADR 022 clause 8).
        kill(pid, signal)
    }
}

/// The kernel facts needed to record where a dispatch was accepted.
///
/// This is deliberately a per-pid read and contains no ancestry policy: the
/// dispatcher owns which ancestors are relevant and when to stop walking.
public enum RealDispatchOriginProcessTable {
    /// Kernel process identifiers are stored in unsigned struct fields, while
    /// Darwin exposes `pid_t` as signed. This is a bit-preserving boundary,
    /// never a narrowing numeric conversion.
    static func processID(for rawValue: UInt32) -> pid_t {
        pid_t(bitPattern: rawValue)
    }

    /// `e_tdev` is an unsigned field, while Darwin's `dev_t` is signed. The
    /// kernel reports no controlling terminal as `NODEV` (all bits set), not
    /// only as zero. Keep every other device-number bit pattern intact rather
    /// than attempting a potentially trapping numeric conversion.
    static func terminalName(
        for deviceNumber: UInt32,
        resolve: (dev_t) -> String?
    ) -> String? {
        guard deviceNumber != 0, deviceNumber != UInt32.max else { return nil }
        return resolve(dev_t(bitPattern: deviceNumber))
    }

    public static func read(_ pid: pid_t) -> (
        startedAt: ProcessStartTime,
        parentProcessID: pid_t,
        command: String?,
        terminal: String?
    )? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_status != UInt32(SZOMB) else { return nil }

        let command: String = withUnsafeBytes(of: &info.pbi_comm) { bytes in
            String(cString: bytes.bindMemory(to: CChar.self).baseAddress!)
        }
        var terminal = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let terminalName = terminalName(for: info.e_tdev) { device in
            terminal.withUnsafeMutableBufferPointer {
                guard let value = devname_r(device, mode_t(S_IFCHR), $0.baseAddress,
                                            Int32($0.count)) else { return nil }
                return String(cString: value)
            }
        }
        return (ProcessStartTime(seconds: Int64(info.pbi_start_tvsec),
                                 microseconds: Int64(info.pbi_start_tvusec)),
                processID(for: info.pbi_ppid), command.isEmpty ? nil : command, terminalName)
    }
}
