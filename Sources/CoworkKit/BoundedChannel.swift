import Darwin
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
/// a blocking `read(2)` loop on a thread of its own (see `draining`), and an
/// actor would make every read of `captured` a suspension point in a poll loop
/// that has to stay cheap.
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
    ///
    /// **`read(2)` itself, and NOT `FileHandle.read(upToCount:)`.** That method
    /// does not mean what its name suggests on a pipe: it blocks until it has
    /// the whole count OR the channel ends, so `read(upToCount: 65536)` against
    /// a program that is still running hands back NOTHING until the program
    /// exits. Measured 2026-09-03, and it is the difference between a source
    /// that works and one that cannot exist: a conversation has to see a reply
    /// while the program is alive, by definition, and this call made every one
    /// of them look like silence. Everything that only ever reads a program
    /// AFTER it has ended — the teardown hook — could not tell the two apart,
    /// which is exactly why the wrong call survived here.
    static func drain(_ handle: FileHandle, into channel: BoundedChannel) {
        let descriptor = handle.fileDescriptor
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let got = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            // Interrupted by a signal is not an ending. Anything else that
            // fails is: a channel cowork can no longer read is one whose
            // remainder nobody will see, and looping on it would spin.
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { break }
            channel.append(Data(buffer[0..<got]))
        }
        try? handle.close()
        channel.end()
    }

    /// The same read, on a thread of its OWN.
    ///
    /// **Never `Task.detached`, and this is not a preference.** `drain` blocks
    /// in `read(2)`, and a detached task blocks a COOPERATIVE thread — of which
    /// there are as many as the machine has cores. Two channels per program and
    /// four programs at once is eight of them held for as long as the slowest
    /// program takes, and once the pool is empty the `Task.sleep` that paces
    /// every wait here can never resume. Measured 2026-09-03: twenty-five
    /// fixtures under the test runner's own parallelism deadlocked outright —
    /// every program blocked on a `read` cowork was no longer able to perform,
    /// and the whole run wedged rather than failing.
    ///
    /// A real thread is the right tool for a blocking read: it is what is
    /// actually happening, it costs one stack, and it cannot starve the pool
    /// that everything else on this server is scheduled on.
    static func draining(_ handle: FileHandle, into channel: BoundedChannel) {
        Thread.detachNewThread { drain(handle, into: channel) }
    }
}
