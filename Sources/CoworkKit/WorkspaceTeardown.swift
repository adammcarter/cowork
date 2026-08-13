import Foundation

/// What a caller declared about tearing its provisioned directory down, frozen
/// into the record at birth (ADR 027 clauses 3 and 4).
///
/// The argv is the CALLER'S command, run as data under ADR 007's rules — never
/// through a shell, never authored or edited by cowork. The endings are the
/// terminal states teardown runs on: `succeeded` by default, widen-only, and
/// recorded here rather than read from configuration so a policy is the one
/// the dispatch was born with, whatever the file says by the time it settles.
public struct TeardownDeclaration: Equatable, Sendable {
    /// The command, whole. The first element is an absolute path; an element
    /// that IS `{workspace}` is substituted whole-element on the invocation
    /// grammar's own rule, and one that merely contains it was refused at
    /// declaration.
    public let argv: [String]
    /// The endings teardown runs on. Always contains `.succeeded` — a
    /// declaration that omits it was refused, so nothing downstream re-checks.
    public let endings: Set<DispatchState>

    /// ADR 027 clause 4: the default runs teardown on `succeeded` only. Every
    /// other ending is a state a person may need to inspect.
    public static let defaultEndings: Set<DispatchState> = [.succeeded]

    /// The store version whose records carry the teardown family of fields —
    /// the birth-frozen declaration, `provisioned`, `everSpawned` and the
    /// two-stage fact. Bumped in the same commit that added the fields, on the
    /// rule `versionThatCarriesAModelRoute` states: a field added without
    /// moving the version leaves nothing able to tell an old record from a
    /// broken new one. Absence below this version is HISTORY and decodes to
    /// the truthful defaults — undeclared, never provably spawned, no fact.
    public static let versionThatCarriesATeardown = 6

    public init(argv: [String], endings: Set<DispatchState> = Self.defaultEndings) {
        self.argv = argv
        self.endings = endings
    }
}

/// What a caller ASKED for at dispatch, before the declaration gate has judged
/// it. One value rather than two sibling arguments, on the workspace-union
/// precedent: the endings live beside their command, so an endings list with
/// nothing to govern is unrepresentable rather than refused.
///
/// `on` carries the caller's raw words — the gate refuses unknown, duplicate
/// and non-terminal names by name, and a typed set here would have swallowed
/// exactly the strings those refusals must carry.
public struct TeardownRequest: Equatable, Sendable {
    public let command: [String]
    public let on: [String]?

    public init(command: [String], on: [String]? = nil) {
        self.command = command
        self.on = on
    }
}

/// What HAPPENED about teardown, in two stages, written after the fact and
/// never predicted (ADR 027 clause 8).
///
/// Stage one is the caller's command: how it exited, whether the deadline
/// killed it, and a bounded slice of what it said. Stage two is cowork's own
/// reclaim, in NEUTRAL wording — a hook like `git worktree remove` may
/// legitimately take the directory with it, and the reclaim finding nothing
/// left to remove is that story ending well, not a failure.
public struct TeardownFact: Equatable, Sendable, Codable {
    public struct Hook: Equatable, Sendable, Codable {
        /// A hook stage that produced no outcome of its own, by name. Neither
        /// case has an exit status and neither is the deadline's — a hook that
        /// never started, or one something else killed, did not report, and a
        /// stage with nothing to report must not read as one that ran
        /// (ADR 027 clause 8).
        public enum Fault: String, Equatable, Sendable, Codable {
            /// The command was never started: the store's declaration was
            /// unrunnable, or the spawn itself failed.
            case notStarted = "not_started"
            /// The command died by a signal that was not cowork's deadline.
            case signalled
        }

        /// The exit status, or `nil` when the command produced none — the
        /// deadline killed it, something else did, or it never started.
        public let exit: Int32?
        /// Whether the fixed deadline expired and the command was stopped.
        public let deadlineExpired: Bool
        /// A bounded slice of what the command said — diagnostics for a
        /// person, never a transcript.
        public let diagnostics: String
        /// Why this stage produced no outcome, or `nil` for a hook that
        /// answered for itself.
        public let fault: Fault?

        public init(exit: Int32?, deadlineExpired: Bool = false, diagnostics: String = "",
                    fault: Fault? = nil) {
            self.exit = exit
            self.deadlineExpired = deadlineExpired
            self.diagnostics = diagnostics
            self.fault = fault
        }
    }

    /// What the reclaim came to. `already_absent` is the neutral word for a
    /// directory the hook had already removed; the refusals carry the reclaim
    /// protocol's own vocabulary.
    public enum Reclaim: String, Equatable, Sendable, Codable {
        case removed
        case alreadyAbsent = "already_absent"
        case refusedBoundary = "refused_boundary"
        case refusedNotCondemned = "refused_not_condemned"
        case mismatchRepaired = "mismatch_repaired"
        case mismatchUnrepaired = "mismatch_unrepaired"
    }

    /// Stage zero: the run BEGAN. Written before the hook is spawned, on this
    /// repo's own record-before-action rule — nothing is authority except a
    /// record that is already durable. Without it a settled record with no
    /// fact is ambiguous between a teardown that will never run and one that
    /// is running right now, and cowork answered with the first for the whole
    /// life of the second.
    public let started: Bool
    /// Stage one. `nil` when the run never reached the hook.
    public let hook: Hook?
    /// Stage two. `nil` when the run never reached the reclaim.
    public let reclaim: Reclaim?

    /// `started` defaults to true: a fact that carries either stage is a fact
    /// about a run that began, and every caller that names one is describing
    /// one that did.
    public init(started: Bool = true, hook: Hook?, reclaim: Reclaim?) {
        self.started = started
        self.hook = hook
        self.reclaim = reclaim
    }
}

/// Runs a settled dispatch's declared teardown: the caller's command first,
/// cowork's reclaim after it, and a fact recorded either way.
///
/// It holds the process seam and the workspace root and NO policy: whether a
/// dispatch is torn down at all was decided by the gates before anything
/// reaches here. Optional on the registry — `nil` is teardown off, so a
/// registry constructed without one acquires no filesystem authority.
public final class TeardownRunner: @unchecked Sendable {
    /// The fixed deadline the caller's command runs under. A hook is cleanup,
    /// not a second worker; one that outlives this is killed and the kill is
    /// recorded.
    public static let hookDeadline: Duration = .seconds(60)
    /// The most of the hook's output that is kept as diagnostics.
    public static let hookOutputBytes = 4096
    /// How long the stage waits for a channel to end AFTER the group has been
    /// killed for still holding it. Short on purpose: the writers are gone, so
    /// this is the kernel closing descriptors, not work being waited for.
    static let channelGrace: Duration = .milliseconds(200)

    private let control: any ProcessControl
    private let root: WorkspaceRoot
    private let deadline: Duration
    /// Where a fault with no record to land on is SAID. Defaulted to stderr —
    /// the same place the registry says a teardown fact it could not write —
    /// and injectable so the saying itself can be pinned rather than assumed.
    /// These are the faults that used to be swallowed by a `try?`.
    private let report: @Sendable (String) -> Void

    /// `deadline` is injectable for tests and defaulted to the named constant
    /// for every production caller — the composition root passes nothing.
    public init(control: any ProcessControl, root: WorkspaceRoot,
                deadline: Duration = TeardownRunner.hookDeadline,
                report: @escaping @Sendable (String) -> Void = TeardownRunner.toStandardError) {
        self.control = control
        self.root = root
        self.deadline = deadline
        self.report = report
    }

    public static let toStandardError: @Sendable (String) -> Void = { said in
        FileHandle.standardError.write(Data("cowork: \(said)\n".utf8))
    }

    /// Run this settled record's declared teardown: hook, then reclaim.
    ///
    /// The hook is spawned through the process seam — its own group, CLOEXEC,
    /// clean signals — from cowork's own directory, never the doomed one, under
    /// a `ChildEnvironment` base carrying no credential keys. A non-zero or
    /// overrunning hook is recorded and NEVER stops the reclaim.
//: @use-case:dispatch.workspace.reclaiming_detaches_before_it_deletes
    public func tearDown(_ record: DispatchRecord) async -> TeardownFact {
        // The gates decided; this only performs. A record without a workspace
        // or a declaration has nothing to run and nothing to reclaim, and
        // saying anything happened about it would be an invention.
        guard let declaration = record.teardown, let workspace = record.workspace else {
            return TeardownFact(hook: nil, reclaim: nil)
        }
        // The stored declaration is UNTRUSTED, exactly as every other value
        // read back off a record is (`ProcessDiscovery` answers `.unreadable`
        // rather than trapping on a malformed sysctl reply). The gate refused
        // each of these shapes before a directory existed, so bytes carrying
        // one never came through it — and `argv[0]` on an empty array is a
        // process-wide trap at settle time, which would take every other live
        // dispatch with it.
        //
        // A refusal, and the refusal HOLDS the directory: this is not a hook
        // that failed, it is a record cowork cannot read its own instruction
        // out of, and a delete on the strength of that is a delete no record
        // explains. Held, said, and left for a person (ADR 027 clause 8).
        if let why = Self.unrunnable(declaration) {
            return TeardownFact(
                hook: TeardownFact.Hook(exit: nil, diagnostics: why, fault: .notStarted),
                reclaim: nil)
        }
        let hook = await runHook(declaration, workspace: workspace)
        // Stage two, whatever the hook did. A directory the hook already took
        // with it — `git worktree remove` ending well — is the NEUTRAL word,
        // never the reclaim protocol's refusal vocabulary.
        let reclaim: TeardownFact.Reclaim
        if !FileManager.default.fileExists(atPath: workspace.path) {
            reclaim = .alreadyAbsent
        } else {
            reclaim = TeardownFact.Reclaim(root.reclaim(ProvisionedWorkspace(
                id: record.id, path: URL(fileURLWithPath: workspace.path),
                identity: workspace.identity)))
        }
        return TeardownFact(hook: hook, reclaim: reclaim)
    }

    /// Why this stored declaration cannot be run, or `nil` when it can.
    ///
    /// The command half of the declaration gate's own shape rules, asked a
    /// second time of the BYTES rather than of a caller: something to run, an
    /// image that resolves the same wherever the hook is started from, and
    /// bytes argv can carry. Asked here and not at decode, because a record
    /// that declared a command it cannot run still declared one, and reading
    /// the declaration away would report the dispatch as one that opted out.
    static func unrunnable(_ declaration: TeardownDeclaration) -> String? {
        guard let image = declaration.argv.first else {
            return "the stored teardown command has no elements, so there is nothing to run"
        }
        guard image.hasPrefix("/") else {
            return "the stored teardown image is not an absolute path: \(image)"
        }
        guard !declaration.argv.contains(where: { $0.contains("\u{0}") }) else {
            return "the stored teardown command holds a NUL byte, which argv cannot carry"
        }
        return nil
    }

    /// Stage one: the caller's command, run as data and measured, never obeyed
    /// (ADR 027 clauses 3 and 8).
    private func runHook(_ declaration: TeardownDeclaration,
                         workspace: ResolvedWorkspace) async -> TeardownFact.Hook {
        // The record's frozen argv, `{workspace}` substituted WHOLE-ELEMENT
        // only with the recorded workspace path — the invocation grammar's own
        // rule. Never a substring replacement, which is the `Invocation:158`
        // trap this grammar exists to avoid. The first element cannot be the
        // token (the gate demanded an absolute path), so only the arguments
        // are substituted.
        let invocation = Invocation(
            executable: declaration.argv[0],
            arguments: declaration.argv.dropFirst().map {
                $0 == Invocation.workspaceToken ? workspace.path : $0
            })
        let stdio = (input: Pipe(), output: Pipe(), errors: Pipe())
        let pid: pid_t
        do {
            // `workspace: nil`: the hook starts in cowork's own directory, NOT
            // the doomed one — a process whose cwd is the tree about to go
            // holds it open and makes the reclaim's rename racy. The
            // environment is the ChildEnvironment base: allow-list plus
            // cowork's reviewed PATH, no credential keys, and no dispatch mark
            // — the dispatch is settled and the hook is not its worker.
            pid = try control.spawn(invocation, in: nil,
                                    environment: ChildEnvironment.built(declaring: [:]),
                                    stdio: stdio)
        } catch {
            // Stage one's own failure story, said rather than swallowed
            // (ADR 027 clause 8) — and it does not stop the reclaim.
            //
            // NAMED as a fault, because the shape alone cannot carry it: no
            // exit and no deadline is the same shape a hook that ran and could
            // not be read leaves, and a stage that says nothing about itself
            // is read as one that worked. The image is checked absolute at
            // DECLARATION and never stat'd, so an ordinary uninstalled command
            // reaches here.
            return TeardownFact.Hook(exit: nil, deadlineExpired: false,
                                     diagnostics: "the hook could not be started: \(error)",
                                     fault: .notStarted)
        }
        // The child owns its three ends from the spawn; a parent still holding
        // them is a pipe that never reaches EOF. The hook is handed nothing on
        // stdin, so the write end goes too and the hook reads EOF at once.
        try? stdio.input.fileHandleForReading.close()
        try? stdio.output.fileHandleForWriting.close()
        try? stdio.errors.fileHandleForWriting.close()
        try? stdio.input.fileHandleForWriting.close()

        // Both channels drained TO EOF — a reader that stopped at the bound
        // would wedge the hook on a full pipe — keeping no more than the
        // output bound of each.
        //
        // Into a shared SINK rather than out of a join, because EOF is not
        // cowork's to promise: a child the hook backgrounded inherits the write
        // end, and a pipe something still holds never ends. A join on that is a
        // wait nothing can end, with the shutdown drain queued behind it. The
        // sink is readable at any moment, so the stage can take what was
        // captured and go on (ADR 020 clause 6: bytes lost are said, never
        // silently waited for).
        let boundedBy = TeardownRunner.hookOutputBytes
        let said = Channel(bound: boundedBy)
        let heard = Channel(bound: boundedBy)
        Task.detached { Self.drain(stdio.output.fileHandleForReading, into: said) }
        Task.detached { Self.drain(stdio.errors.fileHandleForReading, into: heard) }

        // The deadline. A hook is cleanup, not a second worker: one that
        // outlives the bound is killed — the whole group, so a helper it
        // started goes with it — and the kill is recorded as the deadline's.
        let clock = ContinuousClock()
        let expiry = clock.now.advanced(by: deadline)
        var deadlineExpired = false
        var unaskable = false
        while true {
            do {
                if try control.statusWithoutReaping(pid, blocking: false) != nil { break }
            } catch {
                // A seam that cannot answer is NOT an answer. The safe reading
                // stands — the hook is treated as still running, so nothing is
                // reported as an ending nobody observed — and it is said out
                // loud ONCE rather than swallowed, because the difference
                // between a hook that is working and one cowork cannot ask
                // about is the whole of what a person needs here.
                if !unaskable {
                    unaskable = true
                    report("the teardown hook \(pid) could not be asked whether it had "
                        + "ended, so it is being held to its deadline: \(error)")
                }
            }
            if clock.now >= expiry {
                deadlineExpired = true
                _ = control.signalGroup(pid, SIGKILL)
                break
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        // Asked BEFORE the reap, and that ordering is the whole safety of it:
        // until the ending is taken the zombie still reserves the group id,
        // which is this file's stated pid-reuse defence. After the reap the
        // number is free, and `groupIsGone` is a `killpg` — aimed by then at
        // whoever was given it next.
        let groupStillHoldsSomething = !control.groupIsGone(pid)
        let status = (try? control.reap(pid)).map(ExitStatus.init(waitStatus:))

        // The channels. The hook is reaped, so everything IT wrote is already
        // in the pipe; whether that pipe can still END is a question about the
        // GROUP, and the seam answers it rather than a clock guessing. A group
        // holding nothing has no write end left open, so EOF is on its way and
        // waiting for it keeps every byte the hook said. A group still holding
        // something after its leader has gone is holding a child the hook
        // BACKGROUNDED, which inherited the write end — and no wait of
        // cowork's can outlast it (ADR 022 clause 4).
        //
        // The expiry stays as the backstop and nothing more: a holder that left
        // the group entirely is invisible to both questions above. It is NOT
        // this stage's pacing. As pacing it bounded nothing — a hook finishing
        // in 200ms having backgrounded a helper held teardown open for the rest
        // of the minute — and it made the stage's duration a function of a
        // clock the hook had already finished under, which is why the test
        // below had to shrink a ceiling it never meant to exercise.
        while !(said.ended && heard.ended), !groupStillHoldsSomething, clock.now < expiry {
            try? await Task.sleep(for: .milliseconds(20))
        }
        if !(said.ended && heard.ended) {
            // Whatever is still holding the write end is something this hook
            // started, so it goes the way the deadline's own kill takes it:
            // the whole GROUP, which is what the deadline already promises. A
            // second kill on a group already signalled is a no-op.
            _ = control.signalGroup(pid, SIGKILL)
            let closing = clock.now.advanced(by: TeardownRunner.channelGrace)
            while !(said.ended && heard.ended), clock.now < closing {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        // What was captured, whether or not the channels ended. The readers
        // that have not finished keep only their own bounded slice and end
        // when their pipe finally does.
        var diagnostics = Data(said.captured.prefix(boundedBy))
        diagnostics.append(heard.captured.prefix(max(0, boundedBy - diagnostics.count)))

        let exit: Int32?
        var fault: TeardownFact.Hook.Fault?
        if case let .exited(code) = status, !deadlineExpired {
            exit = code
        } else {
            // Killed — by the deadline or by something else — or unreadable.
            // No exit status exists, and inventing one from the signal number
            // would report a stopped hook as one that answered.
            exit = nil
            // Whose kill it was, and the DEADLINE WINS: cowork's own stop is a
            // SIGKILL too, so reading the signal first would relabel every
            // deadline as somebody else's doing. Outside the deadline, a hook
            // something else killed is a fault of its own — a stage with no
            // exit, no deadline and no name is one nothing renders, which is
            // how a cleanup that never completed came to read as a clean
            // teardown (ADR 027 clause 8).
            fault = deadlineExpired ? nil : (status?.wasSignalled == true ? .signalled : nil)
        }
        return TeardownFact.Hook(exit: exit, deadlineExpired: deadlineExpired,
                                 diagnostics: String(decoding: diagnostics, as: UTF8.self),
                                 fault: fault)
    }

    /// One of the hook's channels as it fills: a bounded slice of what has
    /// been said so far, and whether the channel has ended.
    ///
    /// Readable from the stage at any moment, which is the point — a channel
    /// something the hook backgrounded still holds never ends, and a stage
    /// that could only read it by joining would be a stage nothing can end.
    private final class Channel: @unchecked Sendable {
        private let lock = NSLock()
        private let bound: Int
        private var kept = Data()
        private var finished = false

        init(bound: Int) { self.bound = bound }

        var captured: Data { lock.withLock { kept } }
        var ended: Bool { lock.withLock { finished } }

        func append(_ chunk: Data) {
            lock.withLock {
                guard kept.count < bound else { return }
                kept.append(chunk.prefix(bound - kept.count))
            }
        }

        func end() { lock.withLock { finished = true } }
    }

    /// Read this channel to EOF into `channel`, keeping no more than its
    /// bound. The excess is dropped, never blocked on — a hook is not a
    /// transcript source — and the read continues to EOF so a hook is never
    /// wedged on a full pipe.
    private static func drain(_ handle: FileHandle, into channel: Channel) {
        while let chunk = try? handle.read(upToCount: 65536), !chunk.isEmpty {
            channel.append(chunk)
        }
        try? handle.close()
        channel.end()
    }

    /// The records-driven startup pass (risk R3): roll back every ROOT-LEVEL
    /// directory whose dispatch record proves the worker was never spawned.
    ///
    /// A crash between provisioning and the spawn strands the directory at the
    /// root, and the shipped sweep never touches the root — it completes only
    /// work durable condemnation records authorize. This pass closes that leak
    /// through the existing public `rollback()`, and only where the record
    /// proves it: the directory must exist, the record must say provisioned
    /// and never spawned, and a directory with no record is nobody's to guess
    /// about.
    public func sweepNeverSpawned(records: FileSystemDispatchRecords) -> [Reclamation] {
        let identifiers: [DispatchID]
        do {
            identifiers = try records.identifiers()
        } catch {
            // The WHOLE pass, skipped on one store error — every stranded
            // directory left where it is, and until now not a word about it.
            // The directories stay, which is the safe direction, and the
            // reason they stay is said (ADR 001 clause 7: nobody looked is
            // not nothing).
            report("the never-spawned startup pass could not read the records root, so no "
                + "stranded directory was rolled back: \(error)")
            return []
        }
        var outcomes: [Reclamation] = []
        for id in identifiers {
            // One damaged record is passed over, not a reason to abandon the
            // rest — the sweep discipline `Ownership.sweep` already keeps.
            // Only a record that is PROVISIONED and NEVER SPAWNED proves
            // anything: a caller-granted dispatch whose id matches a name at
            // the root is not a licence on that name, and a worker that ran
            // hands the directory to ADR 027 clause 5's gates, terminal or
            // not — startup reconciliation may have ended a crashed record
            // `cancelled`, and `everSpawned == false` is still the proof.
            guard let record = try? records.record(id),
                  record.provisioned, !record.everSpawned,
                  let workspace = record.workspace else { continue }
            // The directory is checked FIRST: a rollback that already
            // happened — at dispatch, or on an earlier startup — is not
            // re-run against a name something else may hold by now.
            var isDirectory = ObjCBool(false)
            guard FileManager.default.fileExists(atPath: workspace.path,
                                                 isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            // Through the existing public rollback, which carries the whole
            // quarantine discipline. Provision records are never unlinked, so
            // the identity check inside still has its authority.
            outcomes.append(root.rollback(ProvisionedWorkspace(
                id: record.id, path: URL(fileURLWithPath: workspace.path),
                identity: workspace.identity)))
        }
        return outcomes
    }
}

private extension TeardownFact.Reclaim {
    /// The reclaim protocol's outcome, in the fact's own vocabulary. Switched
    /// case for case rather than carried by raw value, so a case added to
    /// `Reclamation` stops the build here and is decided about.
    init(_ reclamation: Reclamation) {
        switch reclamation {
        case .removed: self = .removed
        case .refusedBoundary: self = .refusedBoundary
        case .refusedNotCondemned: self = .refusedNotCondemned
        case let .mismatch(repaired):
            self = repaired ? .mismatchRepaired : .mismatchUnrepaired
        }
    }
}
