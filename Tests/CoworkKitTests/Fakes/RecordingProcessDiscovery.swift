import CoworkKit
import Darwin
import Foundation

/// The discovery syscalls, replaced by a scripted process table and a ledger of
/// what was asked — the same shape, and for the same reasons, as
/// `RecordingProcessControl`.
///
/// What the verifier promises is a SEQUENCE and a set of refusals: a fresh
/// scan every pass, an identity check before any signal, and no signal at all
/// to a process the union did not identify. None of that is assertable against
/// the real process table — a pid born between two scans is something the
/// kernel does when it feels like it, which is to say never during a test. So
/// the table is scripted, the calls are recorded in order, and the cases that
/// matter are staged on demand.
///
/// It starts nothing and kills nothing. Every pid here is minted, never real.
final class RecordingProcessDiscovery: ProcessDiscovery, @unchecked Sendable {
    /// One thing that was asked for, in order. The pid travels with each call
    /// because the ordering questions are per process: THIS pid's identity was
    /// checked before THIS pid was signalled.
    enum Call: Equatable {
        case scan
        case identity(pid_t)
        case mark(pid_t)
        case signal(pid_t, Int32)
    }

    /// One scripted process.
    private struct Fixture {
        var identity: ProcessIdentity?
        var mark: MarkReading
        /// The scan number this process first appears on. 1 is "was already
        /// there"; 2 stages the process born between the first scan and the
        /// rescan — the case the stale-list defect lives in.
        var appearsAtScan: Int
        /// Whether a signal removes it. A survivor that shrugs signals off is
        /// how `fault` is staged.
        var diesWhenSignalled: Bool
        /// How many further scans it remains visible for AFTER being
        /// signalled — the kill-to-ESRCH latency, made a decision instead of a
        /// timing accident.
        var scansOfKillLatency: Int
        var signalled = false
        var gone = false
    }

    private let lock = NSLock()
    private var table: [pid_t: Fixture] = [:]
    private var events: [Call] = []
    private var scansSoFar = 0
    private var refusesToScan = false
    private var holdingScans = false
    /// Run at the start of every scan, with the scan number. The seam a test
    /// uses to look at the world mid-survey — or to change it, which is how a
    /// process is born between two passes.
    var onScan: (@Sendable (Int) -> Void)?

    /// What was asked for, in order.
    var calls: [Call] { lock.withLock { events } }

    /// How many fresh scans were made. The vacuous-pass guard: a survey that
    /// never scanned proves nothing, whatever else it claims.
    var scans: Int { lock.withLock { scansSoFar } }

    /// Every signal that was sent, in order.
    var signalled: [Call] {
        lock.withLock { events.filter { if case .signal = $0 { true } else { false } } }
    }

    /// Whether this pid was ever signalled, whatever the signal.
    func wasSignalled(_ pid: pid_t) -> Bool {
        lock.withLock {
            events.contains { if case let .signal(signalled, _) = $0 { signalled == pid }
                else { false } }
        }
    }

    /// Whether this pid's identity was checked before it was first signalled —
    /// the identity-check-then-signal ordering of ADR 022 clause 8, asked of
    /// the ledger rather than raised by a flag.
    func identityWasCheckedBeforeSignalling(_ pid: pid_t) -> Bool {
        lock.withLock {
            guard let signalIndex = events.firstIndex(where: {
                if case let .signal(signalled, _) = $0 { signalled == pid } else { false }
            }) else { return false }
            return events[..<signalIndex].contains { $0 == .identity(pid) }
        }
    }

    // MARK: Scripting the world

    /// One live process, exactly as the kernel would describe it.
    func add(pid: pid_t, mark: MarkReading, group: pid_t, parent: pid_t = 1,
             startedAtSeconds seconds: Int64 = 1_000, microseconds: Int64 = 0,
             appearsAtScan: Int = 1, diesWhenSignalled: Bool = true,
             scansOfKillLatency: Int = 0) {
        lock.withLock {
            table[pid] = Fixture(
                identity: ProcessIdentity(
                    started: ProcessStartTime(seconds: seconds, microseconds: microseconds),
                    group: group, parent: parent),
                mark: mark, appearsAtScan: appearsAtScan,
                diesWhenSignalled: diesWhenSignalled,
                scansOfKillLatency: scansOfKillLatency)
        }
    }

    /// An un-reaped corpse: still in the process table, arguments unreadable,
    /// and — per the liveness contract on `ProcessDiscovery` — with no identity
    /// to report. What a dispatch's own leader looks like while the survey
    /// runs.
    func addZombie(pid: pid_t) {
        lock.withLock {
            table[pid] = Fixture(identity: nil, mark: .unreadable, appearsAtScan: 1,
                                 diesWhenSignalled: false, scansOfKillLatency: 0)
        }
    }

    /// Refuse every scan from here — a discovery that cannot look at all,
    /// which is the staged form of "a required containment action failed".
    func willFailToScan() {
        lock.withLock { refusesToScan = true }
    }

    /// Hold every scan open until `releaseScans()`. The seam that makes "a
    /// second caller arrives mid-survey" a staged fact instead of a race.
    func holdScans() {
        lock.withLock { holdingScans = true }
    }

    func releaseScans() {
        lock.withLock { holdingScans = false }
    }

    /// The scan could not answer.
    struct ScanFault: Error, Equatable {}

    // MARK: ProcessDiscovery

    func livePIDs() async throws -> [pid_t] {
        // Held OUTSIDE the lock, politely: a scan blocked on the lock would
        // also block the test trying to release it.
        while lock.withLock({ holdingScans }) {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let (visible, scan): ([pid_t], Int) = try lock.withLock {
            if refusesToScan {
                events.append(.scan)
                throw ScanFault()
            }
            scansSoFar += 1
            events.append(.scan)
            // The latency countdown advances per SCAN, not per wall-clock
            // tick: a signalled process stays visible for exactly the scripted
            // number of further scans, then is gone. Deterministic, where the
            // kernel's own latency is not.
            for (pid, fixture) in table
                where fixture.signalled && fixture.diesWhenSignalled && !fixture.gone {
                if fixture.scansOfKillLatency > 0 {
                    table[pid]?.scansOfKillLatency -= 1
                } else {
                    table[pid]?.gone = true
                }
            }
            let alive = table.filter { !$0.value.gone && $0.value.appearsAtScan <= scansSoFar }
                .keys.sorted()
            return (Array(alive), scansSoFar)
        }
        onScan?(scan)
        return visible
    }

    func identity(of pid: pid_t) -> ProcessIdentity? {
        lock.withLock {
            events.append(.identity(pid))
            guard let fixture = table[pid], !fixture.gone else { return nil }
            return fixture.identity
        }
    }

    func mark(of pid: pid_t) -> MarkReading {
        lock.withLock {
            events.append(.mark(pid))
            guard let fixture = table[pid], !fixture.gone else { return .unreadable }
            return fixture.mark
        }
    }

    func signalIdentified(_ pid: pid_t, _ signal: Int32) -> Int32 {
        lock.withLock {
            events.append(.signal(pid, signal))
            guard var fixture = table[pid], !fixture.gone else {
                errno = ESRCH
                return -1
            }
            fixture.signalled = true
            table[pid] = fixture
            return 0
        }
    }
}
