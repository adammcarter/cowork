import CoworkKit
import Darwin
import Foundation

/// The syscalls, replaced by a ledger of what was asked for and in which order.
///
/// It exists because the invariant worth defending is a SEQUENCE — no group is
/// signalled after its leader was reaped — and a sequence is the one thing the
/// real calls cannot be asked about. Both succeed; the difference between them
/// is a pid the kernel might reuse minutes later, or never. So the order is
/// recorded instead of inferred, and the reuse the defence exists to survive is
/// granted on demand rather than waited for.
///
/// It starts nothing. Every identifier it hands out is minted, never a real
/// process, because a fake that spawned would be running the very thing whose
/// absence makes these tests fast and repeatable.
final class RecordingProcessControl: ProcessControl, @unchecked Sendable {
    /// What was asked for. The signal number travels with `signalGroup` because
    /// "asked, then made" is two different signals and a ledger that recorded
    /// only "signalled" could not tell a courtesy from a kill.
    enum Call: Equatable { case spawn, statusWithoutReaping, signalGroup(Int32), reap }

    /// Who answers to an identifier now. `nobody` and `aStranger` are kept
    /// apart deliberately: an unheld number is harmless, and one a stranger
    /// holds is the hazard itself.
    enum Owner { case ours, aStranger, nobody }

    /// One thing that was asked for, and of whom. The identifier is not part of
    /// `Call` because a test asserting the ORDER should not have to spell out
    /// numbers the fake invented — but the ordering question is per identifier,
    /// so it is kept here alongside.
    private struct Event {
        let call: Call
        let identifier: pid_t
    }

    private let lock = NSLock()
    private var events: [Event] = []
    private var live: Set<pid_t> = []
    private var freed: Set<pid_t> = []
    private var reusesIdentifiers = false
    /// Minted high and never handed to the kernel. It only has to be unique
    /// within one test.
    private var nextIdentifier: pid_t = 90_001
    private var spawned: pid_t = 0

    /// What was asked for, in order.
    var calls: [Call] { lock.withLock { events.map(\.call) } }

    /// The identifier the last spawn produced, so a test can go on to signal
    /// and reap the thing it just started.
    var lastSpawned: pid_t { lock.withLock { spawned } }

    /// Whether any group was signalled AFTER that same identifier had been
    /// reaped.
    ///
    /// Read out of the ledger every time rather than raised by a flag when it
    /// happens: a fake that answered `true` because it had been told to would
    /// pass its own test while proving nothing, and one that answered `true`
    /// always would be worse still.
    var signalledAfterReaping: Bool {
        lock.withLock {
            var reaped: Set<pid_t> = []
            for event in events {
                switch event.call {
                case .reap:
                    reaped.insert(event.identifier)
                case .signalGroup(_) where reaped.contains(event.identifier):
                    return true
                default:
                    continue
                }
            }
            return false
        }
    }

    /// Hand the identifier straight to somebody unrelated the moment it is
    /// reaped. The kernel does this when it feels like it, which is to say
    /// never during a test; here it is a decision.
    func willReuseIdentifierAfterReaping() {
        lock.withLock { reusesIdentifiers = true }
    }

    /// Who holds this group now.
    func groupOwner(of identifier: pid_t) -> Owner {
        lock.withLock {
            if live.contains(identifier) { return .ours }
            if reusesIdentifiers && freed.contains(identifier) { return .aStranger }
            return .nobody
        }
    }

    /// Three pipes, because `spawn` demands them and no test here cares what is
    /// on the other end. Nothing is written to them and nothing reads them.
    func pipes() -> (input: Pipe, output: Pipe, errors: Pipe) {
        (Pipe(), Pipe(), Pipe())
    }

    func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
               environment: [String: String],
               stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t {
        lock.withLock {
            let identifier = nextIdentifier
            nextIdentifier += 1
            spawned = identifier
            live.insert(identifier)
            events.append(Event(call: .spawn, identifier: identifier))
            return identifier
        }
    }

    /// Recorded, and answered with nothing.
    ///
    /// No ending has been scripted because nothing in this milestone reads one:
    /// there is no guardian yet to decide between an exit and a ceiling, and an
    /// ending invented here would be a decision made by the fake rather than by
    /// the code under test.
    func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t? {
        lock.withLock {
            events.append(Event(call: .statusWithoutReaping, identifier: pid))
            return nil
        }
    }

    func signalGroup(_ group: pid_t, _ signal: Int32) -> Int32 {
        lock.withLock {
            events.append(Event(call: .signalGroup(signal), identifier: group))
            return 0
        }
    }

    func groupIsGone(_ group: pid_t) -> Bool {
        lock.withLock { !live.contains(group) }
    }

    /// The identifier is freed here, which is the whole point of recording it:
    /// everything that happens afterwards is happening to a number this fake no
    /// longer owns.
    func reap(_ pid: pid_t) throws -> Int32 {
        lock.withLock {
            events.append(Event(call: .reap, identifier: pid))
            live.remove(pid)
            freed.insert(pid)
            return 0
        }
    }
}
