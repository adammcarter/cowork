import Foundation

/// Somewhere other than the caller's executor to run the record store's
/// blocking work.
///
/// `FileSystemDispatchRecords` is a plain type with synchronous `throws`
/// methods, and every install it performs issues three `F_FULLFSYNC` barriers —
/// whole-device cache flushes that return only once the drive itself has
/// promised the bytes. Called straight from `Registry`, that runs the barrier ON
/// the actor's executor, so the actor is held for the whole flush and every
/// other caller of it waits: `status`, `list` and `wait` for dispatches that
/// have nothing to do with the one being written queue behind a drive.
///
/// That is a fact about WHERE the syscall runs, not about how much is flushed.
/// Nothing here skips, weakens, defers or batches a barrier; the same three fire
/// per install, in the same order, and `install` still returns only once the
/// drive has answered. What changes is which thread is stopped waiting for it.
///
/// **Serialisation is not this type's job and must never become it.** ADR 021
/// clause 7 requires a record's read-modify-write be serialised; it names the
/// lifecycle actor as the thing doing it, but the store stopped relying on that
/// long ago — several cowork servers run over one record root, so exclusion that
/// lived in one process's memory never held at the boundary that matters
/// (ADR 018 clause 15). `RecordLock` carries it instead: a keyed mutex and an
/// advisory file lock, taken per dispatch, holding across processes and across
/// store instances. Clause 7's requirement therefore survives this change
/// intact, because the thing that satisfies it was never the actor's thread.
///
/// Concurrent rather than serial, and that is safe only BECAUSE of the above:
/// two writers arriving for one dispatch are excluded by that dispatch's lock,
/// which `ConcurrentWriterExclusionTests` pins against a mutation that removes
/// it. Writes to DIFFERENT dispatches genuinely proceed at once — they contend
/// at the device, which they always did, rather than at the control plane.
public final class RecordExecutor: Sendable {
    /// The one every `Registry` shares unless a test hands it another.
    public static let shared = RecordExecutor()

    private let queue: DispatchQueue

    public init(label: String = "cowork.records.barriers") {
        queue = DispatchQueue(label: label, qos: .userInitiated, attributes: .concurrent)
    }

    /// Run `work` off the calling executor and answer what it answered.
    ///
    /// The continuation is resumed exactly once on every path, a throw
    /// included: a record write whose continuation leaked would hang the caller
    /// forever holding a dispatch that may already have committed.
    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// The same, for work that reports by returning rather than by throwing.
    func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }
}
