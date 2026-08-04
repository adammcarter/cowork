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
    private let gate: NSLock
    private let file: URL

    init(root: URL, dispatch: DispatchID, file: URL) {
        gate = Gates.shared.gate(for: Self.key(root: root, dispatch: dispatch))
        self.file = file
    }

    /// Run `body` with this dispatch claimed by exactly one caller, machine-wide.
    ///
    /// Released on every path out, a throw included. A lock left held by a
    /// claim that failed is a dispatch nobody is working on and nobody else may
    /// touch.
    func withExclusion<T>(_ body: () throws -> T) throws -> T {
        gate.lock()
        defer { gate.unlock() }
        let descriptor = try acquire()
        defer { release(descriptor) }
        return try body()
    }

    /// Keyed on the RESOLVED root rather than the one the caller happened to
    /// type. `/tmp/x` and `/private/tmp/x` are one directory, and two spellings
    /// that became two keys would be two mutexes over one record — the exact
    /// exclusion failure this exists to prevent.
    private static func key(root: URL, dispatch: DispatchID) -> String {
        let canonical = root.resolvingSymlinksInPath().standardizedFileURL.path
        // Joined on NUL, which cannot occur in either part. Any printable
        // separator would let two different pairs spell one key.
        return canonical + "\0" + dispatch.value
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
