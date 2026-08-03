import Darwin
import Foundation

/// Where a dispatch stops being a decision and becomes a process. The
/// dispatcher decides; this performs.
public protocol Spawner: Sendable {
    /// Runs the worker and returns once it has finished, with what it produced.
    ///
    /// Takes the invocation a descriptor built rather than a second
    /// description of the same thing: the invocation already knows the
    /// executable, the arguments, what goes on stdin and what the backend adds
    /// to the environment. The workspace stays a separate parameter because it
    /// is a grant the dispatch was given, not part of what the row declared.
    @discardableResult
    func run(_ invocation: Invocation, in workspace: ResolvedWorkspace?) throws -> CompletedRun
}

/// The real one: a child process, the task on its stdin, and what it said read
/// back off its pipes.
public struct ProcessSpawner: Spawner {
    public init() {}

    @discardableResult
    public func run(_ invocation: Invocation,
                    in workspace: ResolvedWorkspace?) throws -> CompletedRun {
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: invocation.executable)
        worker.arguments = invocation.arguments

        // The grant, made real: a confined dispatch starts inside the directory
        // it was given. Unconfined is a deliberate absence, so nothing is set.
        if let workspace {
            worker.currentDirectoryURL = URL(fileURLWithPath: workspace.path)
        }

        // The backend's own entries laid over the inherited environment, so a
        // row naming a model gets it and a worker still has a PATH. Building
        // the child environment from nothing is its own scope and is still a
        // loudly failing named test.
        if !invocation.environment.isEmpty {
            worker.environment = ProcessInfo.processInfo.environment
                .merging(invocation.environment) { _, declared in declared }
        }

        let input = Pipe(), output = Pipe(), errors = Pipe()
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = errors

        try worker.run()

        // Readers start BEFORE the task is written. A worker that fills its
        // output pipe before reading its own stdin would otherwise wedge both
        // ends: the child blocked writing, the parent blocked writing.
        let collectedOutput = Collector(), collectedErrors = Collector()
        for (handle, collector) in [(output.fileHandleForReading, collectedOutput),
                                    (errors.fileHandleForReading, collectedErrors)] {
            let reader = Thread { Self.drain(handle, into: collector) }
            reader.start()
        }

        // Only a backend that asked for its task on stdin gets anything there.
        // A row taking its task in argv has it already, and writing an empty
        // stdin is not the same as writing nothing to a worker that reads it.
        if let stdin = invocation.stdin {
            input.fileHandleForWriting.write(stdin)
        }
        try? input.fileHandleForWriting.close()

        worker.waitUntilExit()

        // The child is gone, but EOF may never arrive: its own helper can
        // outlive it in another process group holding the write end open.
        // Waiting for EOF would strand this call for the grandchild's whole
        // life, so the readers are told to stop.
        //
        // Stopping is not lossy: a stopped reader takes everything already
        // readable before it leaves, and everything the worker wrote before it
        // exited is readable by now. Then we wait for the readers to actually
        // leave — no timeout, because a stopped reader exits within one poll
        // interval, and a deadline here would be an arbitrary guess about
        // scheduling that a loaded machine could lose. That wait is what makes
        // the bytes ours: nothing can be appended after it returns.
        collectedOutput.stop()
        collectedErrors.stop()
        collectedOutput.waitUntilFinished()
        collectedErrors.waitUntilFinished()

        try? output.fileHandleForReading.close()
        try? errors.fileHandleForReading.close()

        return CompletedRun(
            exitStatus: worker.terminationStatus,
            standardOutput: Transcript.keeping(collectedOutput.data),
            standardError: Transcript.keeping(collectedErrors.data),
            terminatedBySignal: worker.terminationReason == .uncaughtSignal)
    }

    /// Read a pipe into `collected` as the bytes are produced.
    ///
    /// `poll` rather than a blocking read, so the stop flag is honoured while
    /// the pipe is merely quiet — a blocking read cannot be interrupted by a
    /// flag it never gets back to check.
    private static func drain(_ handle: FileHandle, into collected: Collector) {
        defer { collected.finish() }
        let descriptor = handle.fileDescriptor
        var buffer = [UInt8](repeating: 0, count: 65536)
        while !collected.stopped {
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, 50)
            if ready < 0 {
                if errno == EINTR { continue }
                return
            }
            if ready == 0 { continue }          // quiet, not gone — ask again
            let read = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if read < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                return
            }
            if read == 0 { return }             // EOF
            collected.append(Data(buffer[0..<read]))
        }

        // Told to stop. Take what is already sitting in the pipe before
        // leaving: the worker has exited, so everything it ever wrote is
        // readable now. This is the difference between stopping and losing the
        // end of the transcript.
        //
        // Bounded, because "still readable" is not the same as "the dead
        // child's backlog": a grandchild that keeps writing would keep this
        // readable forever, and an unbounded loop here never reaches the
        // `defer` — which would hang whoever is waiting for this thread. The
        // backlog cannot exceed the pipe's capacity, so a budget generously
        // above it takes everything the worker left and nothing a grandchild
        // adds afterwards.
        var remaining = Self.backlogBudget
        while remaining > 0 {
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 0) > 0 else { return }
            let read = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if read <= 0 { return }
            collected.append(Data(buffer[0..<read]))
            remaining -= read
        }
    }

    /// How much a stopped drain will still take. A Darwin pipe holds 64KiB, so
    /// this is comfortably above any backlog a departed worker can have left.
    private static let backlogBudget = 1 << 20
}

/// A lock around bytes collected off a worker's pipe by a drain thread.
private final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var collected = Data()
    private var isStopped = false
    /// Raised once, by the drain thread, as it leaves.
    private let departed = DispatchSemaphore(value: 0)

    var data: Data { lock.withLock { collected } }
    var stopped: Bool { lock.withLock { isStopped } }

    func append(_ bytes: Data) { lock.withLock { collected.append(bytes) } }

    /// End the drain even though the pipe may never reach EOF.
    func stop() { lock.withLock { isStopped = true } }

    func finish() { departed.signal() }

    /// Block until the drain thread has gone. A stopped drain leaves within one
    /// poll interval, so this is bounded in practice without asserting a
    /// deadline that a loaded machine could miss.
    func waitUntilFinished() { departed.wait() }
}
