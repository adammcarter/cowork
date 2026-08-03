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
             within bound: ExecutionBound) throws -> CompletedRun
}

/// The real one: a child process, the task on its stdin, and what it said read
/// back off its pipes.
public struct ProcessSpawner: Spawner {
    /// Cowork could not start the worker at all. A fault: nothing ran, and the
    /// caller's request was not wrong.
    public enum SpawnFailure: Error, Equatable {
        case couldNotStart(String, errno: Int32)
    }

    public init() {}

    @discardableResult
    public func run(_ invocation: Invocation,
                    in workspace: ResolvedWorkspace?,
                    within bound: ExecutionBound) throws -> CompletedRun {
        let input = Pipe(), output = Pipe(), errors = Pipe()
        let environment = ChildEnvironment.built(declaring: invocation.environment)

        // `posix_spawn` rather than `Process`, because the three things this
        // scope is about are not expressible through `Process` at all: which
        // descriptors the child inherits, what its signal mask is, and which
        // process group it leads.
        var actions = posix_spawn_file_actions_t?(nil)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, 0)
        posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_adddup2(&actions, errors.fileHandleForWriting.fileDescriptor, 2)
        // The grant, made real: a confined dispatch starts inside the directory
        // it was given. Unconfined is a deliberate absence, so nothing is set.
        if let workspace {
            posix_spawn_file_actions_addchdir_np(&actions, workspace.path)
        }

        var attributes = posix_spawnattr_t?(nil)
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }

        // CLOEXEC_DEFAULT: the child gets the three handles named above and
        // nothing else. Without it `posix_spawn` hands over every descriptor
        // this process holds, so one dispatch captures whatever another had
        // open and keeps it for the captor's whole life — a captured write end
        // means a pipe that never reaches EOF, and a dispatch whose worker is
        // long gone reads silence instead of finishing (ADR 022 clause 4).
        //
        // SETPGROUP with group 0: the worker LEADS its own group, so the group
        // is a thing that can be signalled without signalling cowork.
        //
        // SETSIGMASK/SETSIGDEF: a worker born with a signal blocked or handled
        // is a worker that cannot be stopped by that signal — which would make
        // containment depend on whatever cowork's own mask happened to be.
        var empty = sigset_t()
        var every = sigset_t()
        sigemptyset(&empty)
        sigfillset(&every)
        posix_spawnattr_setsigmask(&attributes, &empty)
        posix_spawnattr_setsigdefault(&attributes, &every)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT
            | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv = ([invocation.executable] + invocation.arguments)
            .map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { $0.map { free($0) } }
            envp.forEach { $0.map { free($0) } }
        }

        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, invocation.executable, &actions, &attributes, argv, envp)
        guard spawned == 0 else {
            throw SpawnFailure.couldNotStart(invocation.executable, errno: spawned)
        }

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
                killpg(pid, SIGKILL)
                var discarded: Int32 = 0
                while waitpid(pid, &discarded, 0) < 0 && errno == EINTR { continue }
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
        if let stdin = invocation.stdin {
            input.fileHandleForWriting.write(stdin)
        }
        try? input.fileHandleForWriting.close()

        // Waited for WITHOUT reaping, so the exit status is known while the
        // group identifier is still held. Reaping here instead would free the
        // identifier before the group is killed, which is the reuse hazard the
        // `defer` above exists to avoid.
        //
        // Polled rather than blocking, because the wait has a ceiling now: a
        // worker that never finishes would otherwise hold this call, and this
        // call is the MCP handler (ADR 019 clause 4).
        var exited = siginfo_t()
        let deadline = ContinuousClock.now + bound.total
        var reachedDeadline = false
        while true {
            exited = siginfo_t()
            let waited = waitid(P_PID, id_t(pid), &exited, WEXITED | WNOWAIT | WNOHANG)
            if waited < 0 && errno == EINTR { continue }
            // si_pid stays zero while nothing has been reported — WNOHANG
            // returns success either way, so the return value alone cannot
            // tell "it exited" from "it has not yet".
            if waited == 0 && exited.si_pid != 0 { break }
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
            killpg(pid, SIGKILL)
            while waitid(P_PID, id_t(pid), &exited, WEXITED | WNOWAIT) < 0 && errno == EINTR {
                continue
            }
        }

        // Everything the worker started goes now, while the un-reaped leader
        // still reserves the number being signalled. Then the leader itself.
        killpg(pid, SIGKILL)
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR { continue }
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
        try run(invocation, in: workspace, within: .default)
    }
}
