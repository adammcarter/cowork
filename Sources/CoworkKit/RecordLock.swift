import Darwin
import Foundation

/// Test seam. `.none` is the build as it stands — no advisory lock at all.
///
/// It is here because an exclusion test needs a control. Run against a store
/// that excludes nobody, the same scenario shows the second claimant sailing
/// straight through; without that, a passing exclusion test could be passing
/// for a slow filesystem or a sleep somewhere rather than for exclusion.
public enum Locking: Sendable { case advisory, none }

/// Exclusion for one dispatch, across processes AND across store instances.
///
/// Two mechanisms, because neither one covers both cases. A POSIX advisory lock
/// is associated with the PROCESS holding it, so two `FileSystemDispatchRecords`
/// over one root inside a single process would both be granted it and both
/// proceed — a keyed mutex covers that, and covers nothing beyond this process.
/// Several cowork servers run over one record root, which is the stdio topology
/// of ADR 029, so the file lock is what stops two of them reading one generation
/// and both installing the next. Atomic rename prevents a torn file; it never
/// prevented two successful claims.
///
/// The mutex is always taken before the file lock and released after it. One
/// order, everywhere, so two claimants can never each hold the half the other
/// is waiting for.
struct RecordLock {
    private let gate: NSLock?
    private let file: URL

    init(root: URL, dispatch: DispatchID, file: URL) {
        gate = Gates.shared.gate(for: Self.key(root: root, scope: "dispatch\u{0}\(dispatch.value)"))
        self.file = file
    }

    /// A claim over a whole records root rather than one dispatch in it.
    ///
    /// The sealed-output ceiling is the one rule in cowork that is about the
    /// ROOT: it is one disk, shared by every dispatch under it and by every
    /// cowork process serving it, so the exclusion that makes it hold cannot be
    /// keyed by dispatch. Gated like a dispatch lock and unlike a lease,
    /// because two stores inside one process would both be granted the file
    /// lock and the whole point is that one check-purge-write-commit runs at a
    /// time.
    init(claiming root: URL, file: URL) {
        gate = Gates.shared.gate(for: Self.key(root: root, scope: "root"))
        self.file = file
    }

    /// One process's lease on its epoch — the same mechanism, on a file that
    /// belongs to a process rather than to a dispatch (ADR 018 clause 15).
    ///
    /// Ungated on purpose. A lease is held for the whole life of the process
    /// that takes it, and a process-global mutex held for that long would wedge
    /// every other holder of that gate for the same duration — turning the thing
    /// that proves a process is alive into the thing that stops it working.
    init(leasing file: URL) {
        gate = nil
        self.file = file
    }

    /// Run `body` with this dispatch claimed by exactly one caller, machine-wide.
    ///
    /// Released on every path out, a throw included. A lock left held by a
    /// claim that failed is a dispatch nobody is working on and nobody else may
    /// touch.
    func withExclusion<T>(_ body: () throws -> T) throws -> T {
        gate?.lock()
        defer { gate?.unlock() }
        let descriptor = try acquire()
        defer { release(descriptor) }
        return try body()
    }

    /// Take this lock only if nobody holds it right now, and keep holding it
    /// until the returned claim goes.
    ///
    /// Non-blocking because acquisition is being used as EVIDENCE. Waiting would
    /// turn "the owner is gone" into "the owner eventually finished", and those
    /// two decide opposite things about a running dispatch. `nil` means somebody
    /// holds it and nothing was touched.
    func seized() throws -> Held? {
        let descriptor = try opened()
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            // Held by someone else, which is an answer rather than a failure.
            if errno == EWOULDBLOCK {
                close(descriptor)
                return nil
            }
            // A signal delivered mid-call is not a refusal, and reading it as
            // one would report a live owner where there is none.
            guard errno == EINTR else {
                let refusal = errno
                close(descriptor)
                throw DispatchRecordFault.cannotWrite("locking \(file.path): errno \(refusal)")
            }
        }
        return Held(descriptor: descriptor)
    }

    /// Run `body` only if this lock is free right now, holding it throughout —
    /// and answer `nil`, having done nothing, when somebody else holds it.
    ///
    /// Held throughout rather than probed. A lock acquired and released proves
    /// nothing, because whoever it was testing for may return the instant after
    /// the release and find its records already decided (ADR 018 clause 15).
    func withExclusionIfFree<T>(_ body: () throws -> T) throws -> T? {
        guard let held = try seized() else { return nil }
        // The claim is the descriptor being open, so it has to outlive the body
        // rather than the last line that mentions it.
        defer { withExtendedLifetime(held) {} }
        return try body()
    }

    /// A lock this process has taken and is still holding.
    ///
    /// Released when the last reference to it goes, and only then, because the
    /// open descriptor IS the claim. There is no way to hand it back early: a
    /// claim released the moment before it is acted on is the probe this design
    /// exists to refuse.
    final class Held: Sendable {
        private let descriptor: Int32

        fileprivate init(descriptor: Int32) {
            self.descriptor = descriptor
        }

        deinit {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
    }

    /// Keyed on the RESOLVED root rather than the one the caller happened to
    /// type. `/tmp/x` and `/private/tmp/x` are one directory, and two spellings
    /// that became two keys would be two mutexes over one record — the exact
    /// exclusion failure this exists to prevent.
    ///
    /// `scope` says WHAT under that root is being claimed — one dispatch, or
    /// the root itself. It carries its own discriminator rather than being the
    /// bare identifier, so a root-wide claim and a dispatch that happened to be
    /// called `root` could never share one gate.
    private static func key(root: URL, scope: String) -> String {
        let canonical = root.resolvingSymlinksInPath().standardizedFileURL.path
        // Joined on NUL, which cannot occur in either part. Any printable
        // separator would let two different pairs spell one key.
        return canonical + "\0" + scope
    }

    /// Open the lock file and wait for whoever holds it.
    ///
    /// Fail closed, always. Every error here is thrown rather than read as
    /// permission to carry on: a claimant that proceeds because it could not
    /// take the lock is precisely the second ending the lock exists to refuse.
    private func acquire() throws -> Int32 {
        let descriptor = try opened()
        while flock(descriptor, LOCK_EX) != 0 {
            // A signal delivered mid-wait is not a refusal. Reading `EINTR` as
            // one would fail a claim for a reason that has nothing to do with
            // the record or with who holds it.
            guard errno == EINTR else {
                let refusal = errno
                close(descriptor)
                throw DispatchRecordFault.cannotWrite("locking \(file.path): errno \(refusal)")
            }
        }
        return descriptor
    }

    /// `record.lock`, created if it is not there and never truncated.
    ///
    /// It carries no content — everything it says is said by existing at one
    /// inode for the dispatch's whole life — so `O_TRUNC` could only add a way
    /// to damage a file whose entire meaning is its identity.
    ///
    /// `O_CLOEXEC` so no worker cowork spawns inherits this descriptor. An
    /// inherited lock outlives the claim that took it and is then held by a
    /// process that knows nothing about the record it is excluding.
    private func opened() throws -> Int32 {
        while true {
            let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            if descriptor >= 0 { return descriptor }
            guard errno == EINTR else {
                throw DispatchRecordFault.cannotWrite(
                    "opening \(file.path) to lock: errno \(errno)")
            }
        }
    }

    /// Unlocked and then closed. The file itself stays where it is: unlinking
    /// it would let the next claimant create a fresh inode while this one is
    /// still held, and two claimants locking two inodes exclude nobody.
    private func release(_ descriptor: Int32) {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}

/// The process-global table of per-dispatch mutexes.
///
/// A gate is never removed. Handing a later claimant a DIFFERENT mutex while an
/// earlier one still holds the old one is the failure this table exists to
/// prevent, and knowing when the last holder has gone would cost a reference
/// count on every path through the store. What it retains is one small lock per
/// dispatch this process has touched.
private final class Gates: @unchecked Sendable {
    static let shared = Gates()

    private let table = NSLock()
    private var gates: [String: NSLock] = [:]

    func gate(for key: String) -> NSLock {
        table.lock()
        defer { table.unlock() }
        if let existing = gates[key] { return existing }
        let fresh = NSLock()
        gates[key] = fresh
        return fresh
    }
}
