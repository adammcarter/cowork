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
    /// LAYER TWO of the cross-layer invariant (the 2026-08-05 capabilities
    /// design, v4): a process image that is not an absolute pathname, refused
    /// before the spawn.
    ///
    /// Its own case, and neither of the two above, because both of those would
    /// misdescribe it: `couldNotStart` is how a `posix_spawn` that RAN reports
    /// its errno — accepting this there would accept exactly the placement the
    /// guard exists to rule out — and `couldNotContain` is a file action or
    /// attribute call reporting an error number, which says nothing about the
    /// process image.
    ///
    /// A TYPED FAILURE and never a precondition. Reaching it means an invariant
    /// the configuration reader was supposed to keep has already been broken —
    /// but killing the process would deny service to every other dispatch on
    /// the strength of one bad row, so it surfaces as a launch failure carrying
    /// its provenance and the resident server stays alive.
    case invalidProcessImagePath(String)
    /// LAYER THREE, and ADR 007 clause 10: the file at the admitted pathname is
    /// not the file the snapshot admitted. A different inode at the same
    /// absolute path is exactly what a package upgrade, a retargeted symlink,
    /// or anyone who can write that path produces — and launching it would run
    /// a program under a descriptor an operator reviewed for a different one.
    ///
    /// The clause's remedy is deliberately a restart and not a re-admission:
    /// re-resolving here would make the recorded identity decorative, checked
    /// against whatever the path leads to NOW, which is the defect rather than
    /// the fix. The same argument the workspace grant already makes about
    /// resolving a directory name a second time.
    case executableChangedSinceAdmission(String)
    /// The admitted file is no longer something this account can execute — gone,
    /// replaced by a directory, or stripped of its execute bit since the
    /// snapshot looked. Clause 10 re-verifies "that identity AND EXECUTABLE
    /// PERMISSION", and this is the second half arriving as cowork's own answer
    /// rather than as a kernel errno from a spawn that was allowed to proceed.
    case executableNoLongerAdmissible(String, became: String)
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
    ///
    /// A grant must still be holding its directory open when this is called.
    /// The kernel reads the descriptor while the spawn runs, so a caller that
    /// released it first hands over a grant that cannot be delivered.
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

    /// Put the child into an already-open directory before it execs.
    ///
    /// Two spellings for one action, because this build runs on releases either
    /// side of the rename: `posix_spawn_file_actions_addfchdir` arrived in
    /// macOS 26 and the `_np` form it replaced is deprecated there. Calling the
    /// old one unconditionally would warn on every current machine; calling the
    /// new one unconditionally would not build against this deployment target.
    private static func addDirectory(_ descriptor: Int32,
                                     to actions: inout posix_spawn_file_actions_t?) -> Int32 {
        if #available(macOS 26.0, *) {
            posix_spawn_file_actions_addfchdir(&actions, descriptor)
        } else {
            posix_spawn_file_actions_addfchdir_np(&actions, descriptor)
        }
    }

    /// LAYER TWO of the cross-layer invariant, and the last place the guarantee
    /// can be held: POSIX is explicit that a non-absolute `posix_spawn` pathname
    /// is interpreted relative to the child working directory AFTER the file
    /// actions run — and this build's file actions put the child into the
    /// CALLER'S WORKSPACE. So a bare or relative image means the workspace
    /// chooses which program runs.
    ///
    /// The reader freezing every accepted executable absolute is not enough on
    /// its own: pre-fix snapshots, internal constructors, restored state and any
    /// future path that bypasses configuration entirely are all unprotected by
    /// it. This is checked before ANY of the spawn is set up, so refusing here
    /// proves the child working directory was never changed and no
    /// workspace-relative image was ever resolved.
    ///
    /// Ordinary `argv` is deliberately untouched. The audit covers every
    /// pathname cowork, the kernel or a spawn file action interprets after the
    /// cwd changes; an argument is the backend's business and MAY be
    /// intentionally workspace-relative, and absolutising one would break
    /// correct configurations to fix a problem they do not have.
    private func demandAnAbsoluteProcessImage(_ image: String) throws {
        guard !image.hasPrefix("/") else { return }
        // Loud in every build, fatal in none. An assertion here would take a
        // resident server down over one bad row — which is the whole reason
        // this is a typed failure — but an invariant cowork failed to keep is
        // still worth saying out loud where an operator can find it.
        FileHandle.standardError.write(Data(
            "cowork: refused a non-absolute process image before the spawn: \(image)\n".utf8))
        throw SpawnFailure.invalidProcessImagePath(image)
    }

    /// LAYER THREE of the cross-layer invariant, and ADR 007 clause 10.
    ///
    /// Layers one and two are both about the NAME: one freezes the configured
    /// spelling absolute, two re-checks at the seam that it still is. Neither
    /// says anything about the BYTES at that name, and `ExecutableResolution`
    /// says so in its own words — *"evidence about the PATHNAME and never about
    /// the bytes: replacement and symlink races remain."*
    ///
    /// So this compares WHICH FILE is there against which file the snapshot
    /// admitted. The window it closes is not microscopic: it is every second
    /// between loading configuration and dispatching, which for a resident
    /// server is hours.
    ///
    /// **What it does not close.** Between this `stat` and `posix_spawn`'s own
    /// resolution of the same pathname there remains a window no check-then-use
    /// can remove. Closing it needs the image to be EXECUTED BY DESCRIPTOR
    /// rather than by name — `fexecve` on a handle opened at admission — which
    /// is clause 4's exec trampoline, and is not built. Clauses 4 and 10 are one
    /// decision wearing two numbers, and this is the half that is reachable
    /// without the trampoline.
    private func demandTheAdmittedExecutable(_ invocation: Invocation) throws {
        // No baseline was recorded, so there is no claim to keep. That is a row
        // whose path had nothing at it when the snapshot looked — an admitted
        // row whose preflight says `unavailable(absent)` — and what happens to
        // it now stays exactly what it was: the kernel's own answer.
        guard let admitted = invocation.executableIdentity else { return }

        let seen = LaunchPreflight.of(invocation.executable)
        guard let present = seen.identity else {
            throw SpawnFailure.executableNoLongerAdmissible(invocation.executable,
                                                            became: seen.wire)
        }
        guard present == admitted else {
            throw SpawnFailure.executableChangedSinceAdmission(invocation.executable)
        }
    }

    public func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                      environment: [String: String],
                      stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t {
        // Before the grant is even opened, let alone applied.
        try demandAnAbsoluteProcessImage(invocation.executable)
        // And before that grant can put the child anywhere: refusing here proves
        // no file action ran and no working directory was ever changed.
        try demandTheAdmittedExecutable(invocation)
        guard let workspace else {
            return try start(invocation, movingInto: nil, environment: environment, stdio: stdio)
        }
        // A grant is delivered as the directory that was opened, or not at all.
        // Falling back to the path would put the worker wherever that name
        // leads NOW, which is the defect this route exists to remove; starting
        // it with no directory action at all would drop a grant somebody made
        // and say nothing about having dropped it. Refusing is the only answer
        // that leaves the caller able to tell what happened.
        let started = try workspace.directory.flatMap { directory in
            // Held open across the syscall by the handle itself. `posix_spawn`
            // reads the descriptor as it runs, so one closed mid-call fails the
            // spawn with `EBADF`.
            try directory.whileOpen { descriptor in
                try start(invocation, movingInto: descriptor,
                          environment: environment, stdio: stdio)
            }
        }
        guard let started else {
            throw SpawnFailure.couldNotContain("the granted directory", errno: EBADF)
        }
        return started
    }

    private func start(_ invocation: Invocation, movingInto directory: Int32?,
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
        // The grant, made real. By DESCRIPTOR and never by name: the directory
        // was opened once at resolution and the child is put into that object,
        // so a directory renamed away in between takes the worker with it and
        // the decoy left answering to the old name gets nothing. Resolving the
        // name a second time here is what made the recorded identity
        // decorative — it was checked against nothing.
        //
        // No action at all when there is no grant, which is a deliberate
        // absence rather than a default directory quietly substituted.
        if let directory {
            try demand("workspace", Self.addDirectory(directory, to: &actions))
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
