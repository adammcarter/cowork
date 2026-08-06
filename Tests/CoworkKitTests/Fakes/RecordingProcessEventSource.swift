import CoworkKit
import Darwin
import Foundation

/// Notification delivery with the timing taken away from the kernel and given
/// to the test.
///
/// Which of two things happened FIRST is what decides an ending — the ceiling
/// passing or the worker exiting — and against a real `DispatchSource` neither
/// can be held while the other is arranged. Here every notice goes through one
/// queue that a test can hold shut and then open, so the losing side of the
/// race can be staged rather than hoped for.
///
/// Arming is not the event. Registering an exit handler says only that somebody
/// is listening; `release()` is where the test says the worker actually went.
/// A source that fired on registration could never stage the case the ceiling
/// exists for.
final class RecordingProcessEventSource: ProcessEventSource, @unchecked Sendable {
    private let lock = NSLock()
    private var withholding = false
    /// Notices waiting to be let through, in the order they were made. A set
    /// would deliver them in whatever order it felt like, and a transcript
    /// assembled that way is not the one the worker wrote.
    private var held: [() -> Void] = []
    private var readers: [Int32: (Data) -> Void] = [:]
    /// Typed listeners, kept apart from `readers` because the two surfaces make
    /// different promises: a byte reader is told only what arrived, a stream
    /// listener is owed exactly one terminal event as well.
    private var streams: [Int32: @Sendable (StreamEvent) -> Void] = [:]
    /// The descriptors somebody armed a reader on, in the order they were
    /// armed. Kept because a test that wants to offer a worker's output has no
    /// other way to name the pipe: the handles belong to whoever spawned, and
    /// arming order is the only thing that says which channel is which.
    private var armed: [Int32] = []

    /// Where output can be offered, oldest arming first. A worker's own stdout
    /// is armed before its stderr, so the first is its answer and the second is
    /// what it said on the way.
    var armedDescriptors: [Int32] { lock.withLock { armed } }

    /// Arm an exit notice. It waits for `release()` — see the note above about
    /// arming not being the event.
    func onExit(of pid: pid_t, _ notify: @escaping @Sendable () -> Void) {
        lock.withLock { held.append(notify) }
    }

    /// The closure is deliberately not `@Sendable`. Bytes are delivered on the
    /// thread that offered them, so a test can collect them into an ordinary
    /// local and read it straight afterwards — which is the only way to assert
    /// ORDER without a semaphore standing between the assertion and the answer.
    func onReadable(descriptor: Int32, _ deliver: @escaping (Data) -> Void) {
        lock.withLock {
            readers[descriptor] = deliver
            armed.append(descriptor)
        }
    }

    /// The typed surface, implemented rather than inherited from the default.
    ///
    /// The default extension is deliberately terminal-free — it turns bytes
    /// into `.bytes` and can never say how a channel ended, because a double
    /// with no descriptor has no end-of-file to report. A test that needs to
    /// stage an ENDING has to be able to say which one, so this double keeps
    /// the listener and lets `end(_:on:)` deliver it.
    func onStream(descriptor: Int32, _ deliver: @escaping @Sendable (StreamEvent) -> Void) {
        lock.withLock {
            streams[descriptor] = deliver
            armed.append(descriptor)
        }
    }

    /// How this channel stopped producing — the one terminal event the typed
    /// contract owes a listener.
    ///
    /// `.failed(errno:)` is the reason this exists. A hard read error and a
    /// clean end-of-file are the same silence from outside, and the whole point
    /// of the typed contract is that a sealer must be able to tell "I have
    /// everything" from "I lost an unknown amount". Nothing but a double can
    /// stage that: a real pipe cannot be made to return EIO on demand.
    func end(_ event: StreamEvent, on descriptor: Int32) {
        let delivery: (() -> Void)? = lock.withLock {
            guard let deliver = streams[descriptor] else { return nil }
            let notice = { deliver(event) }
            guard !withholding else {
                held.append { notice() }
                return nil
            }
            return notice
        }
        delivery?()
    }

    /// Hold everything from here. Nothing already delivered comes back, and
    /// nothing new gets through until `release()`.
    func withhold() {
        lock.withLock { withholding = true }
    }

    /// Let everything through, oldest first, before returning.
    ///
    /// Synchronous on purpose: a test that had to wait to find out whether the
    /// release worked would be timing the scheduler rather than the seam.
    func release() {
        let releasing = lock.withLock {
            withholding = false
            let waiting = held
            held = []
            return waiting
        }
        // Outside the lock. A notice that reached back into this source —
        // arming another handler, or offering more bytes — would otherwise
        // deadlock against the release that delivered it.
        releasing.forEach { $0() }
    }

    /// Bytes off a descriptor, delivered now unless the source is holding.
    func offer(_ data: Data, on descriptor: Int32) {
        let delivery: (() -> Void)? = lock.withLock {
            // Either surface, whichever this descriptor was armed on.
            let byteReader = readers[descriptor]
            let streamListener = streams[descriptor]
            guard byteReader != nil || streamListener != nil else { return nil }
            let notice = {
                byteReader?(data)
                streamListener?(.bytes(data))
            }
            guard !withholding else {
                held.append { notice() }
                return nil
            }
            return notice
        }
        delivery?()
    }

    /// Forget the lot — handlers and anything still held. A withheld notice
    /// released after a test stopped caring is a callback into a torn-down
    /// world.
    func stop() {
        lock.withLock {
            held = []
            readers = [:]
            streams = [:]
        }
    }
}
