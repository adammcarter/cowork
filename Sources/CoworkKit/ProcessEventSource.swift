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
    /// Stop delivering anything further. Registration outlives the thing it
    /// watches — a descriptor is closed and its number handed to somebody
    /// else — so a source nobody stopped is a handler running on a stranger's
    /// bytes.
    func stop()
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
        source.setEventHandler {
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
        live.keep(source)
        source.resume()
    }

    public func stop() { live.cancelAll() }

    /// One serial queue and the sources feeding it, so deliveries for a worker
    /// arrive one at a time and in order. A concurrent queue would let two
    /// reads of one pipe be handed on in whichever order they finished, which
    /// is a transcript nobody wrote.
    private final class LiveSources: @unchecked Sendable {
        let queue = DispatchQueue(label: "cowork.process-events")
        private let lock = NSLock()
        private var sources: [any DispatchSourceProtocol] = []

        func keep(_ source: any DispatchSourceProtocol) {
            lock.withLock { sources.append(source) }
        }

        /// Cancelled and forgotten. Dispatch releases a cancelled source's
        /// handler, which is what breaks the reference the handler holds back
        /// to its own source.
        func cancelAll() {
            let stopping = lock.withLock {
                let held = sources
                sources = []
                return held
            }
            stopping.forEach { $0.cancel() }
        }
    }
}
