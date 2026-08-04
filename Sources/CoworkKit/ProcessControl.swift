import Darwin
import Foundation

/// Cowork could not start the worker at all. A fault: nothing ran, and the
/// caller's request was not wrong.
public enum SpawnFailure: Error, Equatable {
    case couldNotStart(String, errno: Int32)
    /// Cowork could not set up the containment the spawn depends on. Its own
    /// fault, and fatal to the run on purpose: these calls return an error
    /// number rather than setting `errno`, so ignoring them would spawn a
    /// worker with no process group, no descriptor containment, or the wrong
    /// stdio — every containment promise silently absent while the run reported
    /// success (ADR 022).
    case couldNotContain(String, errno: Int32)
}

/// The kernel calls containment is made of, behind something a test can drive.
///
/// Everything dangerous here is an ORDERING. Kill the group while the leader is
/// still un-reaped and the number being signalled is one nobody else can hold;
/// reap first and the same signal lands on whatever process inherited it. That
/// distinction is invisible in the return values — both calls succeed — so
/// against the raw syscalls the invariant can only be asserted by waiting for
/// the kernel to recycle a pid, which is not a test. The calls therefore go
/// behind a seam, where the sequence itself is the observable thing.
///
/// It is deliberately five verbs and no policy. Deciding what to signal, when
/// the grace has run out and which ending is reported belongs to the caller;
/// this only performs.
public protocol ProcessControl: Sendable {
    /// Start the worker leading its own process group, and report its
    /// identifier. The three handles are the caller's to close: the child owns
    /// its ends from this instant, and a parent still holding them is a pipe
    /// that never reaches EOF.
    func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
               environment: [String: String],
               stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t
    /// Status WITHOUT reaping — the zombie keeps the group id reserved,
    /// which is the whole pid-reuse defence.
    ///
    /// `nil` means nothing has been reported yet, which only a non-blocking ask
    /// can say. A blocking one does not return until there is an ending.
    func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t?
    /// Signal the whole group. The group rather than the child because a
    /// grandchild outliving its parent shell is the ordinary shape of an agent
    /// CLI, and the child alone leaves that grandchild running.
    func signalGroup(_ group: pid_t, _ signal: Int32) -> Int32
    /// Whether the group holds nothing any more.
    func groupIsGone(_ group: pid_t) -> Bool
    /// Take the ending and free the identifier, returning the raw wait status.
    ///
    /// Nothing may signal the group after this. The number is available for
    /// reuse from the instant it returns, so a later signal is aimed at
    /// whichever process was given it next.
    func reap(_ pid: pid_t) throws -> Int32
}

/// The real one: these are the syscalls themselves, and every flag below was
/// put there by a defect that had already happened.
public struct RealProcessControl: ProcessControl {
    public init() {}

    /// Fail the spawn when a setup call did. Nothing downstream can detect a
    /// missing file action or attribute, so an unchecked one becomes a worker
    /// running outside every boundary this type exists to draw.
    private func demand(_ what: String, _ result: Int32) throws {
        guard result == 0 else { throw SpawnFailure.couldNotContain(what, errno: result) }
    }

    public func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                      environment: [String: String],
                      stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t {
        let (input, output, errors) = stdio

        // `posix_spawn` rather than `Process`, because the three things this
        // scope is about are not expressible through `Process` at all: which
        // descriptors the child inherits, what its signal mask is, and which
        // process group it leads.
        var actions = posix_spawn_file_actions_t?(nil)
        try demand("file actions", posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try demand("stdin", posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, 0))
        try demand("stdout", posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, 1))
        try demand("stderr", posix_spawn_file_actions_adddup2(&actions, errors.fileHandleForWriting.fileDescriptor, 2))
        // The grant, made real: a confined dispatch starts inside the directory
        // it was given. Unconfined is a deliberate absence, so nothing is set.
        if let workspace {
            try demand("workspace", posix_spawn_file_actions_addchdir_np(&actions, workspace.path))
        }

        var attributes = posix_spawnattr_t?(nil)
        try demand("spawn attributes", posix_spawnattr_init(&attributes))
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
        try demand("signal mask", posix_spawnattr_setsigmask(&attributes, &empty))
        try demand("signal dispositions", posix_spawnattr_setsigdefault(&attributes, &every))
        try demand("spawn flags", posix_spawnattr_setflags(&attributes,
            Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP
                | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)))
        try demand("process group", posix_spawnattr_setpgroup(&attributes, 0))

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
        return pid
    }

    /// `WNOWAIT` on both paths, so asking how the worker ended never costs the
    /// identifier that answer is about.
    public func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t? {
        var reported = siginfo_t()
        var options = WEXITED | WNOWAIT
        if !blocking { options |= WNOHANG }
        while true {
            reported = siginfo_t()
            let waited = waitid(P_PID, id_t(pid), &reported, options)
            if waited < 0 {
                // A signal delivered mid-wait is not an answer about the
                // worker, so it is asked again rather than reported.
                if errno == EINTR { continue }
                // Anything else means cowork cannot find out how this ended —
                // most plainly ECHILD, a child that is not ours to wait for.
                // Reading that as "still running" would spin until the ceiling
                // and report a timeout that never happened, which is worse than
                // admitting the run is unaccounted for (ADR 001 clause 8).
                throw SpawnFailure.couldNotContain("waiting for \(pid)", errno: errno)
            }
            // si_pid stays zero while nothing has been reported — WNOHANG
            // returns success either way, so the return value alone cannot
            // tell "it exited" from "it has not yet".
            if !blocking && reported.si_pid == 0 { return nil }
            return reported
        }
    }

    public func signalGroup(_ group: pid_t, _ signal: Int32) -> Int32 {
        killpg(group, signal)
    }

    /// Asked with signal 0, which delivers nothing and checks everything the
    /// delivery would have checked.
    ///
    /// Only `ESRCH` is gone. `EPERM` means something is wearing that number
    /// which cowork may not signal, and reporting it as gone would licence
    /// handing the identifier on while a stranger still answers to it.
    public func groupIsGone(_ group: pid_t) -> Bool {
        guard killpg(group, 0) != 0 else { return false }
        return errno == ESRCH
    }

    /// A failed wait would otherwise leave a zero status, which reads as a
    /// clean success — a verdict cowork invented rather than observed. So it
    /// throws instead of returning one.
    public func reap(_ pid: pid_t) throws -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno == EINTR { continue }
            throw SpawnFailure.couldNotContain("reaping \(pid)", errno: errno)
        }
        return status
    }
}
