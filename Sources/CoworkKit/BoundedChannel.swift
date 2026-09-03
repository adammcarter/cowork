import Foundation

/// One channel of a short-lived helper process as it fills: a bounded slice of
/// what has been said so far, whether the channel has ended, and whether it
/// tried to say more than the bound allows.
///
/// Readable from the caller at any moment, which is the point — a channel
/// something the helper backgrounded still holds never ends, and a caller that
/// could only read it by joining would be a caller nothing can end.
///
/// Extracted from `TeardownRunner`, which had the first one, because the models
/// listing needs exactly this and a second private copy is how two readers come
/// to disagree about what a bound means. `LiveMirror` has a type of the same
/// name and it is NOT this one — it is a ring cursor over a dispatch's retained
/// transcript, sharing only the word.
///
/// `@unchecked Sendable` over a lock rather than an actor: the draining side is
/// a blocking `read(2)` loop on a detached task, and an actor would make every
/// read of `captured` a suspension point in a poll loop that has to stay cheap.
final class BoundedChannel: @unchecked Sendable {
    private let lock = NSLock()
    private let bound: Int
    private var kept = Data()
    private var finished = false
    private var overflowed = false

    init(bound: Int) { self.bound = bound }

    var captured: Data { lock.withLock { kept } }
    var ended: Bool { lock.withLock { finished } }

    /// Whether MORE than the bound arrived.
    ///
    /// Its own fact rather than `captured.count == bound`, and the difference
    /// is the whole reason it exists: a channel that said exactly the bound and
    /// stopped is complete, and one that said a byte more is a channel whose
    /// remainder nobody has seen. A caller that must not report a truncated
    /// answer as a whole one cannot tell those apart from the byte count.
    var overflowedTheBound: Bool { lock.withLock { overflowed } }

    func append(_ chunk: Data) {
        lock.withLock {
            let room = bound - kept.count
            if chunk.count > room { overflowed = true }
            guard room > 0 else { return }
            kept.append(chunk.prefix(room))
        }
    }

    func end() { lock.withLock { finished = true } }

    /// Read `handle` to EOF into `channel`, keeping no more than its bound. The
    /// excess is dropped, never blocked on — a helper is not a transcript
    /// source — and the read continues to EOF so the helper is never wedged on
    /// a full pipe.
    ///
    /// A caller that must not read a gigabyte can watch `overflowedTheBound`
    /// and stop the process itself; this loop's job is only to never be the
    /// thing that blocks.
    static func drain(_ handle: FileHandle, into channel: BoundedChannel) {
        while let chunk = try? handle.read(upToCount: 65536), !chunk.isEmpty {
            channel.append(chunk)
        }
        try? handle.close()
        channel.end()
    }
}
