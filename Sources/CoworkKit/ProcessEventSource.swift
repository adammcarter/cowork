import Darwin
import Dispatch
import Foundation

/// Where a worker ending and a pipe filling stop being kernel events and become
/// something cowork was told about.
///
/// It is a seam for the same reason `ProcessControl` is one, and for one more:
/// which of two things happened FIRST is what decides an ending — the ceiling
/// passing or the worker exiting — and against a real `DispatchSource` a test
/// cannot hold the exit notice while the clock moves. Delivery is therefore
/// somebody's decision rather than the kernel's, so a test can be that
/// somebody.
public protocol ProcessEventSource: Sendable {
    /// Call `notify` once this process has ended.
    ///
    /// The notice says only that it ended. What it ended AS is read separately,
    /// through `ProcessControl`, because reading it here would mean reaping it
    /// here — and reaping is the one thing that must stay with whoever owns the
    /// ordering.
    func onExit(of pid: pid_t, _ notify: @escaping @Sendable () -> Void)
    /// Call `deliver` with each run of bytes this descriptor produces, in the
    /// order the descriptor produced them. A transcript assembled out of order
    /// would be a different answer from the one the worker gave.
    func onReadable(descriptor: Int32, _ deliver: @escaping @Sendable (Data) -> Void)
    /// Stop delivering from this descriptor, and do not return until the
    /// delivery that was in flight has finished.
    ///
    /// Its own call rather than `stop()`, because a run gives its output
    /// streams up while it is still holding the exit notice. Awaited rather
    /// than asked and forgotten: the caller closes the descriptor next, and a
    /// handler still inside a read would then be reading a number the kernel
    /// has already handed to somebody else.
    func stopReading(_ descriptor: Int32) async
    /// Stop delivering anything further. Registration outlives the thing it
    /// watches — a descriptor is closed and its number handed to somebody
    /// else — so a source nobody stopped is a handler running on a stranger's
    /// bytes.
    func stop()
}

public extension ProcessEventSource {
    /// A source that delivers on the offering thread has nothing in flight to
    /// wait for, so there is nothing here to stop.
    ///
    /// Defaulted rather than required, because the promise this call makes is
    /// about a delivery that runs SOMEWHERE ELSE. A source with no queue of its
    /// own cannot be mid-read when it is asked to stop, and demanding an
    /// implementation from one would only get an empty body written out again.
    func stopReading(_ descriptor: Int32) async {}
}

/// The real one, backed by `DispatchSource`.
///
/// NOTHING CONSTRUCTS THIS YET. It exists so that milestone 4 has a delivery to
/// swap the recording fake for; the code that will use it — the guardian — does
/// not exist in this build, and wiring it in ahead of that owner would mean
/// handlers firing with nobody to receive them.
public struct RealProcessEventSource: ProcessEventSource {
    /// The sources, held for their whole lives. A `DispatchSource` nobody
    /// retains is cancelled when the last reference goes, so a source stored
    /// only in a local would stop delivering the moment registration returned.
    private let live = LiveSources()

    public init() {}

    public func onExit(of pid: pid_t, _ notify: @escaping @Sendable () -> Void) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit,
                                                      queue: live.queue)
        source.setEventHandler { notify() }
        live.keep(source)
        source.resume()
    }

    public func onReadable(descriptor: Int32, _ deliver: @escaping @Sendable (Data) -> Void) {
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: live.queue)
        let stopped = CancelGate()
        source.setEventHandler {
            // ONE read of a fixed size per event, never a loop to EAGAIN. The
            // queue below is serial, and it is also the queue on which this
            // source's cancellation runs — so a handler that kept reading while
            // a grandchild kept writing would never give the cutoff a turn, and
            // the run would hang waiting for a stream nobody could stop.
            var buffer = [UInt8](repeating: 0, count: 65536)
            let read = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if read < 0 {
                // Readable and then not is ordinary: another reader may have
                // taken the bytes first. Anything else is the descriptor
                // failing, and a source left armed on one of those spins.
                if errno == EINTR || errno == EAGAIN { return }
                source.cancel()
                return
            }
            // EOF. The source stays readable for ever once the write end has
            // gone, so a handler that did not cancel here would run in a loop
            // reading nothing until the process ended.
            if read == 0 {
                source.cancel()
                return
            }
            deliver(Data(buffer[0..<read]))
        }
        // Installed now, before anything can cancel. The handler above cancels
        // itself at EOF, so a gate wired up only when somebody asks to stop
        // would be wired to a source that had already finished — and the asker
        // would wait for a handler that ran minutes ago.
        source.setCancelHandler { stopped.open() }
        live.keep(source, reading: descriptor, until: stopped)
        source.resume()
    }

    public func stopReading(_ descriptor: Int32) async {
        guard let reader = live.giveUp(descriptor) else { return }
        reader.source.cancel()
        await reader.stopped.opened()
    }

    public func stop() { live.cancelAll() }

    /// One serial queue and the sources feeding it, so deliveries for a worker
    /// arrive one at a time and in order. A concurrent queue would let two
    /// reads of one pipe be handed on in whichever order they finished, which
    /// is a transcript nobody wrote.
    private final class LiveSources: @unchecked Sendable {
        /// One source and the gate that says it has really stopped.
        struct Reader {
            let source: any DispatchSourceProtocol
            let stopped: CancelGate
        }

        let queue = DispatchQueue(label: "cowork.process-events")
        private let lock = NSLock()
        private var sources: [any DispatchSourceProtocol] = []
        /// The readers, by the descriptor each one watches, so a run can give
        /// up one stream without touching the exit notice it is still waiting
        /// on.
        private var readers: [Int32: Reader] = [:]

        func keep(_ source: any DispatchSourceProtocol) {
            lock.withLock { sources.append(source) }
        }

        func keep(_ source: any DispatchSourceProtocol, reading descriptor: Int32,
                  until stopped: CancelGate) {
            lock.withLock {
                sources.append(source)
                readers[descriptor] = Reader(source: source, stopped: stopped)
            }
        }

        /// Hand this descriptor's reader to the caller and forget it, so a
        /// second ask cannot cancel a source twice or wait on a gate nobody
        /// will open again.
        func giveUp(_ descriptor: Int32) -> Reader? {
            lock.withLock { readers.removeValue(forKey: descriptor) }
        }

        /// Cancelled and forgotten. Dispatch releases a cancelled source's
        /// handler, which is what breaks the reference the handler holds back
        /// to its own source.
        func cancelAll() {
            let stopping = lock.withLock {
                let held = sources
                sources = []
                readers = [:]
                return held
            }
            stopping.forEach { $0.cancel() }
        }
    }
}

/// Raised once, when a source has genuinely stopped delivering.
///
/// It exists because `cancel()` is a request rather than an answer: Dispatch
/// returns from it immediately and runs the cancel handler afterwards, so a
/// caller that closed the descriptor on the strength of that return would be
/// closing it out from under a handler still inside a read.
///
/// It stays open once opened. A source that cancelled itself at EOF has already
/// stopped, and a waiter arriving after that must be answered rather than left
/// holding on for an event that has been and gone.
final class CancelGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func open() {
        let releasing = lock.withLock {
            isOpen = true
            let held = waiting
            waiting = []
            return held
        }
        // Outside the lock, because a resumed waiter runs on this thread and
        // would otherwise deadlock against the open that released it.
        releasing.forEach { $0.resume() }
    }

    func opened() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let already = lock.withLock { () -> Bool in
                guard !isOpen else { return true }
                waiting.append(continuation)
                return false
            }
            if already { continuation.resume() }
        }
    }
}
