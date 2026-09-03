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
    /// Start a worker that must OUTLIVE this process, and report its identifier.
    ///
    /// Everything the attached spawn promises still holds — the absolute image,
    /// the admitted executable, the grant delivered by descriptor, no inherited
    /// descriptors, a clean signal mask — and two things change:
    ///
    /// ```
    ///   the stdio are FILES        no pipe of this process reaches the worker,
    ///                              so the parent's death cannot raise SIGPIPE
    ///                              in it — the measured cause of an attached
    ///                              worker dying
    ///   its own SESSION            no controlling terminal, so a ^C to the
    ///                              starting session's foreground group never
    ///                              reaches it
    /// ```
    ///
    /// The identifier is still the group: a session leader leads its own group,
    /// so `killpg` works exactly as it does for an attached worker and cancel is
    /// unchanged. It is still this process's CHILD while this process lives —
    /// `setsid` changes the session and not the parentage — so an attached-style
    /// wait still works here, and only a LATER cowork has to read the ending off
    /// the disk.
    ///
    /// There is no handle to hand back and nothing for the caller to close. The
    /// files are the transcript, and they are the caller's to read afterwards.
    func spawnDetached(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                       environment: [String: String],
                       sinks: DetachedSinks) throws -> pid_t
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

public extension ProcessControl {
    /// A seam that has not been taught to detach REFUSES to, and says so.
    ///
    /// Loudly rather than quietly, and that is the whole reason this default
    /// exists at all. The alternative shapes are both worse: making every
    /// implementation write the verb turns a fake that will never be asked into
    /// a page of dead code, and a default that spawned an ATTACHED worker
    /// instead would hand back a running pid for a dispatch whose record says
    /// its worker outlives this process — so a later cowork would go looking to
    /// adopt something that died with its parent.
    ///
    /// `couldNotContain` and not `couldNotStart`: nothing ran, and what failed
    /// is the containment this seam was asked to provide.
    func spawnDetached(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                       environment: [String: String],
                       sinks: DetachedSinks) throws -> pid_t {
        throw SpawnFailure.couldNotContain("detaching is not built into this spawn seam",
                                           errno: ENOTSUP)
    }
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

    public func spawnDetached(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                              environment: [String: String],
                              sinks: DetachedSinks) throws -> pid_t {
        // AGAINST THE ROW'S OWN IMAGE, and this is the ordering that matters
        // most on this path. The image `posix_spawn` is handed below is
        // `/bin/sh` — the wrapper — so a build that audited the SPAWNED image
        // would audit the shell and let a relative or replaced row image through
        // underneath it. Layers two and three are asked about the executable the
        // row named, before the wrapper argv exists.
        try demandAnAbsoluteProcessImage(invocation.executable)
        try demandTheAdmittedExecutable(invocation)

        // The directory the four files live in, made before anything is opened:
        // `posix_spawn_file_actions_addopen` reports its failure at the SPAWN
        // and not at the add, so a missing directory would come back as a spawn
        // that started nothing with no idea why.
        do {
            try FileManager.default.createDirectory(
                at: sinks.output.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw SpawnFailure.couldNotContain("the detached output directory", errno: EIO)
        }

        // The row's command, wrapped so the shell writes down how it ended. The
        // wrapper substitutes nothing and knows nothing about which agent this
        // is: `$0` is the exit file and `"$@"` is the row's own executable and
        // arguments, passed through in order.
        let wrapped = Invocation(
            executable: DetachedEnding.shell,
            // NO identity, deliberately. The identity that was admitted belongs
            // to the row's image and has already been checked against it above;
            // carrying it onto `/bin/sh` would compare the shell's inode with a
            // baseline taken of something else and refuse every detached launch.
            arguments: ["-c", DetachedEnding.program, sinks.exit.path,
                        invocation.executable] + invocation.arguments,
            environment: invocation.environment)

        guard let workspace else {
            return try startDetached(wrapped, movingInto: nil,
                                     environment: environment, sinks: sinks)
        }
        let started = try workspace.directory.flatMap { directory in
            try directory.whileOpen { descriptor in
                try startDetached(wrapped, movingInto: descriptor,
                                  environment: environment, sinks: sinks)
            }
        }
        guard let started else {
            throw SpawnFailure.couldNotContain("the granted directory", errno: EBADF)
        }
        return started
    }

    private func startDetached(_ invocation: Invocation, movingInto directory: Int32?,
                               environment: [String: String],
                               sinks: DetachedSinks) throws -> pid_t {
        var actions = posix_spawn_file_actions_t?(nil)
        try demand("file actions", posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }

        // Stdin from the TASK FILE where the row delivers one, and `/dev/null`
        // where it does not. Never a descriptor of this process's: a worker that
        // reads its own stdin has to reach end-of-file, and the parent that
        // would have closed a pipe for it may already be gone.
        let stdin = sinks.input?.path ?? "/dev/null"
        try demand("stdin", posix_spawn_file_actions_addopen(&actions, 0, stdin, O_RDONLY, 0))
        // APPEND, so the worker and anything it starts interleave whole writes
        // rather than overwriting each other at a shared offset. TRUNC as well,
        // so a re-used directory never prepends a previous run's bytes to this
        // one's transcript.
        let sink = O_WRONLY | O_CREAT | O_APPEND | O_TRUNC | O_NOFOLLOW
        try demand("stdout", posix_spawn_file_actions_addopen(&actions, 1, sinks.output.path,
                                                              sink, 0o600))
        try demand("stderr", posix_spawn_file_actions_addopen(&actions, 2, sinks.errors.path,
                                                              sink, 0o600))
        if let directory {
            try demand("workspace", Self.addDirectory(directory, to: &actions))
        }

        var attributes = posix_spawnattr_t?(nil)
        try demand("spawn attributes", posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }

        var empty = sigset_t()
        var every = sigset_t()
        sigemptyset(&empty)
        sigfillset(&every)
        try demand("signal mask", posix_spawnattr_setsigmask(&attributes, &empty))
        try demand("signal dispositions", posix_spawnattr_setsigdefault(&attributes, &every))
        // SETSID INSTEAD OF SETPGROUP, and it is a replacement rather than an
        // addition: a session leader leads its own group by construction, so
        // `killpg(pid, …)` still reaches the whole tree and cancel is unchanged.
        //
        // What it buys is stated honestly, because it is NOT what keeps the
        // worker alive — measured 2026-09-03, a worker with files and its own
        // group survives its parent's SIGKILL with no session change at all.
        // What the new session buys is a worker with NO CONTROLLING TERMINAL:
        // a `^C` delivered to the starting session's foreground group, or a
        // SIGHUP when that terminal closes, reaches every attached worker and no
        // detached one.
        try demand("spawn flags", posix_spawnattr_setflags(&attributes,
            Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSID
                | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)))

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
