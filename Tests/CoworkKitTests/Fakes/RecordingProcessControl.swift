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

    /// Cowork could not start the worker. Scripted rather than arranged,
    /// because arranging a real spawn failure means naming a path that does not
    /// exist and then depending on it staying that way.
    enum Fault: Error, Equatable { case cannotSpawn }

    /// One spawn exactly as it was asked for.
    ///
    /// Kept whole rather than reduced to "a spawn happened", because what a
    /// worker is started WITH is the dispatch decision under test: the command
    /// that was built, the directory it was allowed to work in, and the
    /// environment it was born with — which is where the exec-time mark of
    /// ADR 022 clause 7 travels.
    struct Spawn: Equatable {
        let invocation: Invocation
        let workspace: ResolvedWorkspace?
        let environment: [String: String]
        /// Runtime facts sampled before the fake returns from `spawn`. These
        /// distinguish a directory that existed when the worker was started
        /// from one created later to satisfy an assertion.
        let workspaceWasDirectoryBeforeSpawn: Bool?
        let workspaceWasEmptyBeforeSpawn: Bool?
        /// The identifier this spawn produced, so a test can go on to script
        /// how that particular worker ended.
        let identifier: pid_t
    }

    /// One detached spawn, exactly as it was asked for. The sinks are kept
    /// because WHERE a detached worker's bytes go is the dispatch decision
    /// under test, exactly as the workspace is for an ordinary one.
    struct DetachedSpawn: Equatable {
        let invocation: Invocation
        let workspace: ResolvedWorkspace?
        let environment: [String: String]
        let sinks: DetachedSinks
        let identifier: pid_t
    }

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
    /// Endings a test has decided, by identifier. Held apart from `live`
    /// because they are different facts: a marked child has ENDED and is still
    /// un-reaped, which is exactly the window the ordering under test lives in.
    private var endings: [pid_t: Int32] = [:]
    /// Minted high and never handed to the kernel. It only has to be unique
    /// within one test.
    private var nextIdentifier: pid_t = 90_001
    private var spawned: pid_t = 0
    private var started: [Spawn] = []
    private var startedDetached: [DetachedSpawn] = []
    private var refusesToSpawn = false

    /// What was asked for, in order.
    var calls: [Call] { lock.withLock { events.map(\.call) } }

    /// Every spawn, in order, exactly as it was asked for.
    var spawns: [Spawn] { lock.withLock { started } }
    /// The DETACHED spawns, kept in their own ledger rather than mixed into
    /// `spawns` with a flag. A test asking "was this worker detached?" is asking
    /// which VERB was called, and a shared list with a boolean on it is one an
    /// assertion can pass on by forgetting to read the boolean.
    var detachedSpawns: [DetachedSpawn] { lock.withLock { startedDetached } }

    /// Every identifier this fake handed out, in order, so a test can script an
    /// ending for each of many concurrent workers without having watched them
    /// start.
    var spawnedIdentifiers: [pid_t] { lock.withLock { started.map(\.identifier) } }

    /// Refuse every spawn from here. Nothing is recorded for a spawn that did
    /// not happen — a ledger entry for one would let a test asserting "nothing
    /// was started" pass while something was.
    func willRefuseToSpawn() {
        lock.withLock { refusesToSpawn = true }
    }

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

    /// This identifier has already ended, with this status, and nobody has
    /// reaped it.
    ///
    /// The one ending this fake will script, and only when a test says so. It
    /// exists for the case that cannot be staged any other way: the worker is
    /// GONE and only the notice is late, which is the difference between asking
    /// which event happened and asking which continuation the scheduler
    /// resumed.
    func markExited(_ pid: pid_t, status: Int32) {
        lock.withLock { endings[pid] = status }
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

    /// The detached verb, recorded in its own ledger and starting nothing —
    /// exactly as `spawn` starts nothing, and for its reason.
    func spawnDetached(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                       environment: [String: String],
                       sinks: DetachedSinks) throws -> pid_t {
        try lock.withLock {
            if refusesToSpawn { throw Fault.cannotSpawn }
            let identifier = nextIdentifier
            nextIdentifier += 1
            spawned = identifier
            live.insert(identifier)
            startedDetached.append(DetachedSpawn(invocation: invocation, workspace: workspace,
                                                 environment: environment, sinks: sinks,
                                                 identifier: identifier))
            events.append(Event(call: .spawn, identifier: identifier))
            return identifier
        }
    }

    func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
               environment: [String: String],
               stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t {
        try lock.withLock {
            if refusesToSpawn { throw Fault.cannotSpawn }
            let identifier = nextIdentifier
            nextIdentifier += 1
            spawned = identifier
            live.insert(identifier)
            var isDirectory: ObjCBool = false
            let wasDirectory = workspace.map {
                FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory)
                    && isDirectory.boolValue
            }
            let wasEmpty = workspace.map {
                (try? FileManager.default.contentsOfDirectory(atPath: $0.path).isEmpty) == true
            }
            started.append(Spawn(invocation: invocation, workspace: workspace,
                                 environment: environment,
                                 workspaceWasDirectoryBeforeSpawn: wasDirectory,
                                 workspaceWasEmptyBeforeSpawn: wasEmpty,
                                 identifier: identifier))
            events.append(Event(call: .spawn, identifier: identifier))
            return identifier
        }
    }

    /// Recorded, and answered with nothing unless a test scripted an ending.
    ///
    /// Nothing is invented here. An unmarked identifier reports nothing at all —
    /// which is what a running worker looks like — because an ending this fake
    /// made up would be a decision taken by the fake rather than by the code
    /// under test.
    func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t? {
        lock.withLock {
            events.append(Event(call: .statusWithoutReaping, identifier: pid))
            guard let status = endings[pid] else { return nil }
            // Assembled by hand because nothing here has waited on a real
            // child. `si_pid` is filled in for the same reason the real seam
            // reads it: a zero there is how "nothing reported yet" is told
            // apart from an ending.
            var reported = siginfo_t()
            reported.si_pid = pid
            reported.si_code = CLD_EXITED
            reported.si_status = status
            return reported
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
    ///
    /// The scripted ending goes with it. A reaped child answers nothing, and a
    /// fake that kept answering would let a wait made after the reap look like
    /// a successful one.
    ///
    /// The exit code is shifted into the wait status the kernel would return,
    /// rather than handed back as it stands. The two encodings are not the same
    /// — the low bits of a wait status are the signal that stopped the child —
    /// so a fake that answered both waits with one number would report an
    /// ordinary exit code as a killed worker.
    func reap(_ pid: pid_t) throws -> Int32 {
        lock.withLock {
            events.append(Event(call: .reap, identifier: pid))
            live.remove(pid)
            freed.insert(pid)
            guard let code = endings.removeValue(forKey: pid) else { return 0 }
            return (code & 0xff) << 8
        }
    }
}
