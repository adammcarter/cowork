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
    func run(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
             within bound: ExecutionBound, markedAs dispatch: DispatchID?,
             offering channel: DeclarationChannel?) throws -> CompletedRun
}

/// The real one: a child process, the task on its stdin, and what it said read
/// back off its pipes.
public struct ProcessSpawner: Spawner {
    /// The failure kept its old spelling when it moved out to the seam that
    /// raises it. Callers name it after the type that throws it, and the throw
    /// still comes from here.
    public typealias SpawnFailure = CoworkKit.SpawnFailure

    /// The syscalls, which are no longer written out below. What stayed here is
    /// the ORDER they are made in — kill the group before the leader is reaped,
    /// never after — because that order is this type's whole subject and the
    /// seam holds no policy at all.
    private let control: any ProcessControl = RealProcessControl()

    public init() {}

    @discardableResult
    public func run(_ invocation: Invocation,
                    in workspace: ResolvedWorkspace?,
                    within bound: ExecutionBound,
                    markedAs dispatch: DispatchID? = nil,
                    offering channel: DeclarationChannel? = nil) throws -> CompletedRun {
        let input = Pipe(), output = Pipe(), errors = Pipe()
        let environment = ChildEnvironment.built(declaring: invocation.environment,
                                                 marking: dispatch, offering: channel)

        let pid = try control.spawn(invocation, in: workspace, environment: environment,
                                    stdio: (input, output, errors))

        // The child owns these now. Holding the parent's copies open would
        // mean stdin never reaches EOF for the worker and the output pipes
        // never reach EOF for us.
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()

        // Whatever happens from here — a normal return, a throw, a timeout
        // later — the group the worker leads does not outlive this call. A
        // grandchild that outlives its parent shell is the ordinary shape of an
        // agent CLI, which is why the GROUP is what goes rather than the child.
        //
        // `reaped` is what makes this safe rather than merely well-meant. A
        // process identifier is free for reuse the moment it is reaped, and a
        // group identifier stays reserved only while some process still has it
        // — so killing the group AFTER reaping the leader can, in principle,
        // signal a group that a later process was given the same number. The
        // leader is therefore left un-reaped until the group is gone: a zombie
        // still holds its group identifier, so nothing else can be given it.
        //
        // What this does NOT cover, and cannot: a cowork that is SIGKILLed
        // never runs this. Containing that needs a process outside cowork
        // holding a death pipe — the guardian of ADR 022 clause 3.
        var reaped = false
        defer {
            if !reaped {
                _ = control.signalGroup(pid, SIGKILL)
                // Whatever the reap says is unusable on this path: the run is
                // already leaving by another door, and the only thing that
                // matters is that the leader stops being a zombie.
                _ = try? control.reap(pid)
            }
        }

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
        //
        // On its own thread, because handing the task over BLOCKS once the task
        // is bigger than a pipe will hold — and every real brief is. Written
        // here on the way to the wait, a worker that never reads its own stdin
        // would hold this call before the deadline below had begun to apply:
        // the one shape the ceiling most exists for.
        //
        // Measured, not reasoned about: writing to a worker that exited without
        // reading raised SIGPIPE and took the whole process down. Cowork dying
        // because a worker ignored its stdin is not a containment defect, it is
        // cowork losing every other dispatch it was holding.
        let stdinHandle = input.fileHandleForWriting
        let stdinDescriptor = stdinHandle.fileDescriptor
        fcntl(stdinDescriptor, F_SETNOSIGPIPE, 1)
        let writer = Thread {
            // Closed through the handle that owns it, never with a bare
            // `close`: the handle closes it again when it goes, and closing a
            // descriptor twice aborts the process — which is the same failure
            // this thread exists to prevent, arriving by another door.
            defer { try? stdinHandle.close() }
            guard var remaining = invocation.stdin, !remaining.isEmpty else { return }
            while !remaining.isEmpty {
                let written = remaining.withUnsafeBytes {
                    Darwin.write(stdinDescriptor, $0.baseAddress, $0.count)
                }
                if written < 0 {
                    if errno == EINTR { continue }
                    // EPIPE: the worker is gone or shut its own stdin. That is
                    // the worker's business, not a fault of cowork's — the run
                    // is judged on what it produced, and a partly delivered
                    // task shows up there.
                    return
                }
                remaining.removeFirst(written)
            }
        }
        writer.start()

        // Waited for WITHOUT reaping, so the exit status is known while the
        // group identifier is still held. Reaping here instead would free the
        // identifier before the group is killed, which is the reuse hazard the
        // `defer` above exists to avoid.
        //
        // Polled rather than blocking, because the wait has a ceiling now: a
        // worker that never finishes would otherwise hold this call, and this
        // call is the MCP handler (ADR 019 clause 4).
        let deadline = ContinuousClock.now + bound.total
        var reachedDeadline = false
        while true {
            // Nothing reported is the only case that keeps waiting. A wait that
            // cannot answer is thrown by the seam rather than read as "still
            // running", which would spin until the ceiling and report a timeout
            // that never happened (ADR 001 clause 8).
            if try control.statusWithoutReaping(pid, blocking: false) != nil { break }
            if ContinuousClock.now >= deadline {
                reachedDeadline = true
                break
            }
            usleep(20_000)
        }

        // The ceiling passed. The group goes, and then the ordinary wait below
        // reports what that produced — a worker killed here is reported as
        // killed, which is true, alongside the deadline that explains why.
        //
        // ADR 018 clause 8 says a timeout claims the ending before it kills.
        // Nothing else can claim in this build: dispatch blocks one caller and
        // the record is settled after this returns, so there is no competing
        // claimant for the ordering to matter to. When the resident station of
        // ADR 029 arrives, the claim moves ahead of this kill.
        if reachedDeadline {
            // Asked, then made (ADR 022 clause 6). SIGKILL cannot be handled by
            // anything, so going straight to it denies a worker the chance to
            // flush a partial answer or stop the children it started — and the
            // evidence the report carries is worse for it.
            //
            // The grace is bounded and then SIGKILL follows regardless, because
            // a worker that traps the asking and ignores it must not become
            // unkillable by doing so.
            _ = control.signalGroup(pid, SIGTERM)
            let civil = ContinuousClock.now + bound.grace
            grace: while ContinuousClock.now < civil {
                do {
                    if try control.statusWithoutReaping(pid, blocking: false) != nil { break grace }
                } catch {
                    // A wait that cannot answer ends the GRACE, not the run.
                    // The SIGKILL below is unconditional, so all an
                    // unanswerable wait costs the worker is the courtesy it was
                    // being given — and the run is still judged by the reap.
                    break grace
                }
                usleep(20_000)
            }
            _ = control.signalGroup(pid, SIGKILL)
            do {
                _ = try control.statusWithoutReaping(pid, blocking: true)
            } catch SpawnFailure.couldNotContain(_, errno: let refusal) {
                // Renamed for the report. Two waits can fail with the same
                // number, and "after its deadline" is the only thing that says
                // which one the run died at.
                throw SpawnFailure.couldNotContain("reaping \(pid) after its deadline",
                                                   errno: refusal)
            }
        }

        // Everything the worker started goes now, while the un-reaped leader
        // still reserves the number being signalled. Then the leader itself.
        _ = control.signalGroup(pid, SIGKILL)
        let status = try control.reap(pid)
        reaped = true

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

        let signalled = (status & 0x7f) != 0
        return CompletedRun(
            exitStatus: signalled ? (status & 0x7f) : (status >> 8) & 0xff,
            standardOutput: Transcript.keeping(collectedOutput.data),
            standardError: Transcript.keeping(collectedErrors.data),
            terminatedBySignal: signalled,
            reachedDeadline: reachedDeadline)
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

public extension Spawner {
    /// The ordinary call, bounded by the standing ceiling. Every dispatch is
    /// bounded; this only spares each caller from restating it.
    @discardableResult
    func run(_ invocation: Invocation, in workspace: ResolvedWorkspace?) throws -> CompletedRun {
        try run(invocation, in: workspace, within: .default, markedAs: nil, offering: nil)
    }

    /// Bounded, unmarked. The mark belongs to a dispatch, and not every caller
    /// of a spawn is one.
    @discardableResult
    func run(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
             within bound: ExecutionBound) throws -> CompletedRun {
        try run(invocation, in: workspace, within: bound, markedAs: nil, offering: nil)
    }

    /// Bounded and marked, with no declaration channel.
    @discardableResult
    func run(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
             within bound: ExecutionBound, markedAs dispatch: DispatchID?) throws -> CompletedRun {
        try run(invocation, in: workspace, within: bound, markedAs: dispatch, offering: nil)
    }
}
