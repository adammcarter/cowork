@testable import CoworkKit
import Foundation
import Testing

/// The runner itself (ADR 027 clauses 3 and 8): the caller's command as argv —
/// never a shell — from cowork's own directory, under a constructed
/// environment, inside a fixed deadline, with bounded capture; then the
/// reclaim, whatever the hook did. A hook is cleanup, and nothing cleanup does
/// may change what the run meant or stop the directory going.
///
/// Everything here runs real processes against a throwaway root in a temp
/// directory, with the canary asserted around every removal.
@Suite
struct WorkspaceTeardownRunnerTests {
    private static let deletionCanary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    private let stage: URL
    private let root: WorkspaceRoot

    init() throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("teardown-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        root = try WorkspaceRoot(at: stage.appendingPathComponent("root", isDirectory: true))
    }

    private func runner(deadline: Duration = TeardownRunner.hookDeadline) -> TeardownRunner {
        TeardownRunner(control: RealProcessControl(), root: root, deadline: deadline)
    }

    /// A settled, clean, complete record over a real provisioned directory —
    /// the only shape that ever reaches the runner, because the gates run
    /// first.
    private func settledDeclared(argv: [String]) throws -> (record: DispatchRecord,
                                                            directory: URL) {
        let id = DispatchID()
        let workspace = try root.provision(for: id)
        let record = DispatchRecord(
            id: id, backend: "helper", task: "work",
            workspace: ResolvedWorkspace(path: workspace.path.path,
                                         identity: workspace.identity),
            provisioned: true,
            teardown: TeardownDeclaration(argv: argv))
            .started()
            .settled(as: Verdict(state: .succeeded, strength: .exitCodeOnly),
                     with: RetainedOutput(standardOutput: Transcript(text: "done")))
            .settling(RetainedOutput(standardOutput: Transcript(text: "done")),
                      containment: .clean, sawEOF: .yes)
        return (record, workspace.path)
    }

    /// What the runner said about a fault with no record to land on, collected
    /// rather than left to stderr — the saying is the behaviour under test.
    private final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        var spoken: [String] { lock.withLock { lines } }
        func note(_ line: String) { lock.withLock { lines.append(line) } }
    }

    /// The real seam in every respect but one: it can never say whether a
    /// process has ended. Real spawns, real kills, real reaps — so what the
    /// runner does with an unanswerable poll is the only thing being staged.
    private struct UnaskableControl: ProcessControl {
        private let real = RealProcessControl()

        func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                   environment: [String: String],
                   stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t {
            try real.spawn(invocation, in: workspace, environment: environment, stdio: stdio)
        }

        func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t? {
            throw DispatchRecordFault.cannotRead("staged: the seam cannot answer")
        }

        func signalGroup(_ group: pid_t, _ signal: Int32) -> Int32 {
            real.signalGroup(group, signal)
        }

        func groupIsGone(_ group: pid_t) -> Bool { real.groupIsGone(group) }
        func reap(_ pid: pid_t) throws -> Int32 { try real.reap(pid) }
    }

    private func hook(_ name: String, body: String) throws -> String {
        let file = stage.appendingPathComponent("\(name).sh")
        try "#!/bin/bash\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    // MARK: Stage one — the hook, recorded and never obeyed

    @Test func `a non-zero hook is recorded and the reclaim still proceeds`() async throws {
        let noisy = try hook("noisy", body: """
            echo "leftover lock" >&2
            exit 7
            """)
        let (record, directory) = try settledDeclared(argv: [noisy, "{workspace}"])

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.exit == 7, "the exit status is a measurement, kept")
        #expect(fact.hook?.deadlineExpired == false)
        #expect(fact.hook?.diagnostics.contains("leftover lock") == true,
                "what the hook said travels as bounded diagnostics")
        #expect(fact.reclaim == .removed,
                "a failed hook is recorded, never obeyed — the reclaim is cowork's own")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a hook that already removed the directory settles stage two neutrally`()
        async throws {
        // `git worktree remove` is the whole reason the hook exists, and it
        // takes the directory with it. The reclaim finding nothing left is
        // that story ending well — never a failure story.
        let remover = try hook("remover", body: #"rm -rf "$1""#)
        let (record, directory) = try settledDeclared(argv: [remover, "{workspace}"])

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.exit == 0)
        #expect(fact.reclaim == .alreadyAbsent,
                "neutral wording: the directory was already gone, and that is the whole fact")
        #expect(fact.reclaim != .refusedNotCondemned,
                "the reclaim protocol's refusal vocabulary is not borrowed for a non-event")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a hook that overruns the deadline is killed, recorded, and the reclaim proceeds`()
        async throws {
        let stuck = try hook("stuck", body: "sleep 60")
        let (record, directory) = try settledDeclared(argv: [stuck, "{workspace}"])

        let began = ContinuousClock.now
        let fact = await runner(deadline: .milliseconds(300)).tearDown(record)
        let elapsed = began.duration(to: .now)

        // The bound's ONE job is to separate "the 300ms deadline fired" from
        // "the hook's own 60-second sleep finished". Ten seconds did that and
        // also failed on a busy machine — measured at 10.81s during a
        // full-suite run on 2026-08-15 while passing in isolation.
        //
        // A red that means EITHER "the deadline is fake" OR "the machine was
        // loaded" is worse than no assertion: it teaches its own failures to be
        // explained away, and this suite deschedules a test for six to fourteen
        // seconds under parallel load. Thirty keeps a 2x margin under the sleep
        // it must be distinguished from and a 20x allowance over the deadline
        // itself, so it can only fail for the reason it names.
        //
        // The rule is really proved by `deadlineExpired` below — this is the
        // guard against a deadline that is recorded but never enforced.
        #expect(elapsed < .seconds(30),
                "the deadline is real: a wedged hook cannot hold teardown open for its 60s sleep")
        #expect(fact.hook?.deadlineExpired == true, "the kill is recorded as the deadline's")
        #expect(fact.reclaim == .removed, "an overrunning hook does not stop the reclaim")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `hook output is captured bounded`() async throws {
        let flood = try hook("flood", body: """
            head -c 200000 /dev/zero | tr '\\0' 'x'
            exit 5
            """)
        let (record, directory) = try settledDeclared(argv: [flood, "{workspace}"])

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.exit == 5)
        let kept = fact.hook?.diagnostics.utf8.count ?? 0
        #expect(kept > 0, "some of what the hook said is kept")
        #expect(kept <= TeardownRunner.hookOutputBytes,
                "and no more than the named bound — a hook is not a transcript source")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test(.timeLimit(.minutes(1)))
    func `a hook that leaves a child holding the pipe cannot wedge teardown`()
        async throws {
        // The deadline bounded the hook PROCESS and nothing else, while the
        // capture read both channels to EOF — and a backgrounded grandchild
        // inherits the write end, so EOF never comes. The hook exits, the
        // drain waits for ever, and the shutdown drain waits behind it: cowork
        // never leaves. This repo already knows the shape — a captured write
        // end is a pipe that never reaches EOF (ADR 022 clause 4).
        //
        // What ends this stage is the holder still being there, so the hook
        // runs under its own PRODUCTION ceiling and every number below is the
        // product's answer. It used to run under an injected 400ms, which was
        // never a claim about the hook — it was the only way to keep the stage
        // short while the stage's length was the leftover budget of a clock the
        // hook had already finished under. That injected ceiling bounded the
        // hook PROCESS too, and under the parallel suite a real shell does not
        // reach `exit 0` inside 400ms: the ceiling killed a still-starting
        // shell, `exit` came back nil, and a scheduling race read as a product
        // defect. Its signature was this test's own elapsed clock passing while
        // the assertions beneath it failed.
        //
        // The 1-minute limit is a backstop and not a measurement: `sleep 300`
        // outlives it, so a stage that waited for EOF, or waited out the
        // ceiling's remainder, cannot reach these assertions at all.
        let backgrounder = try hook("backgrounder", body: """
            sleep 300 &
            echo "left a child behind"
            exit 0
            """)
        let (record, directory) = try settledDeclared(argv: [backgrounder, "{workspace}"])

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.deadlineExpired == false, """
            the hook answered inside its own ceiling, so what ended this stage was the \
            channel's holder being gone — never the deadline standing in for it
            """)
        #expect(fact.hook?.exit == 0, "the hook itself answered for itself, and that stands")
        #expect(fact.hook?.diagnostics.contains("left a child behind") == true,
                "what was captured up to that point is kept, never discarded with the wait")
        #expect(fact.reclaim == .removed, "and the reclaim still runs")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: A hook stage that produced no outcome says so

    @Test func `a hook that never started is not reported as a clean teardown`() async throws {
        // The image is checked absolute at DECLARATION and never stat'd, so a
        // command whose file is gone by the time the dispatch settles — moved,
        // uninstalled, on an unmounted volume — reaches the spawn and fails
        // there. The caller's cleanup provably did not run, and a fact that
        // said only "reclaimed" would report that as a teardown that worked.
        let vanishing = try hook("vanishing", body: "exit 0")
        let (record, directory) = try settledDeclared(argv: [vanishing, "{workspace}"])
        try FileManager.default.removeItem(atPath: vanishing)

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.fault == .notStarted,
                "a hook that never started is a teardown HOOK FAULT, named as one")
        #expect(fact.hook?.exit == nil, "there is no exit status, and none is invented")
        #expect(fact.hook?.deadlineExpired == false, "and this is not the deadline's doing")
        #expect(fact.hook?.diagnostics.contains("could not be started") == true,
                "the reason travels with the fault (ADR 027 clause 8)")
        #expect(fact.reclaim == .removed, """
            and the reclaim still proceeds — a teardown failure never changes what \
            happens to the directory, only what is REPORTED about it
            """)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a hook killed by something other than the deadline is not reported as an exit`()
        async throws {
        // Self-signalled, so nothing has to race: the hook dies by SIGKILL
        // well inside the deadline. It produced no exit status, and cowork did
        // not stop it — reporting either would be an invention.
        let suicidal = try hook("suicidal", body: "kill -KILL $$")
        let (record, directory) = try settledDeclared(argv: [suicidal, "{workspace}"])

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.fault == .signalled,
                "a hook something else killed is a fault of its own, not a silent nothing")
        #expect(fact.hook?.exit == nil)
        #expect(fact.hook?.deadlineExpired == false,
                "the deadline is cowork's own kill, and this one was not cowork's")
        #expect(fact.reclaim == .removed, "the reclaim proceeds, exactly as for any hook")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a hook the deadline killed keeps the deadline's word, not the signal's`()
        async throws {
        // Precedence, pinned: cowork's own stop is a SIGKILL too, and reading
        // the signal first would relabel every deadline as somebody else's
        // kill.
        let stuck = try hook("stuck-precedence", body: "sleep 60")
        let (record, _) = try settledDeclared(argv: [stuck, "{workspace}"])

        let fact = await runner(deadline: .milliseconds(300)).tearDown(record)

        #expect(fact.hook?.deadlineExpired == true)
        #expect(fact.hook?.fault == nil,
                "the deadline accounts for this hook entirely; a second word would double-report")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: A stored declaration is untrusted input

    @Test(arguments: [
        (why: "no elements at all", argv: [String]()),
        (why: "a relative image", argv: ["true", "{workspace}"]),
        (why: "a NUL byte argv cannot carry", argv: ["/bin/echo", "a\u{0}b"]),
    ])
    func `a stored declaration cowork cannot run is refused, never trapped on`(
        why: String, argv: [String]
    ) async throws {
        // The declaration gate refuses each of these before any directory
        // exists, so a record carrying one has bytes nobody wrote through the
        // gate — a hand-edited file, a partial write, a build that once wrote
        // less. Store input is untrusted everywhere else in this repo
        // (`ProcessDiscovery` answers `.unreadable` rather than trapping), and
        // an unchecked `argv[0]` here traps the whole PROCESS at settle time,
        // taking every other live dispatch with it.
        let (record, directory) = try settledDeclared(argv: argv)

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.fault == .notStarted,
                "\(why): nothing was started, and the fact says so rather than nothing at all")
        #expect(fact.hook?.exit == nil, "an unstarted hook has no exit status to report")
        #expect(fact.hook?.diagnostics.isEmpty == false,
                "and it carries why, because a fault without its reason is not a report")
        #expect(fact.reclaim == nil, """
            the reclaim is HELD: a record cowork cannot read its own declaration out of is \
            not one it may delete a directory on the strength of — the safe direction
            """)
        #expect(FileManager.default.fileExists(atPath: directory.path),
                "so the directory is still there for a person to look at")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `a seam that cannot say whether the hook ended is reported, not read as running`()
        async throws {
        // `try?` on the status poll made an unanswerable seam indistinguishable
        // from a hook that is still working, for the whole deadline. The safe
        // reading is the right one — nothing is reported as an ending nobody
        // observed — but the silence is not: a person cannot tell a slow hook
        // from a seam cowork cannot ask.
        let quick = try hook("quick-unaskable", body: "exit 0")
        let (record, directory) = try settledDeclared(argv: [quick, "{workspace}"])
        let said = Said()
        let runner = TeardownRunner(control: UnaskableControl(), root: root,
                                    deadline: .milliseconds(300),
                                    report: { said.note($0) })

        let fact = await runner.tearDown(record)

        #expect(said.spoken.count == 1, """
            said once for the run, not once per poll: a report a person has to scroll past \
            is a report they stop reading — spoken: \(said.spoken.count)
            """)
        #expect(said.spoken.first?.contains("could not be asked") == true)
        #expect(fact.hook?.exit == nil, """
            and the safe reading stands: no ending is claimed from a seam that never \
            answered, so the hook is held to its deadline
            """)
        #expect(fact.hook?.deadlineExpired == true)
        #expect(fact.reclaim == .removed, "the reclaim is unaffected, as it is by every fault")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: Where and as whom the hook runs

    @Test func `the hook runs from cowork's directory with a constructed environment`()
        async throws {
        // The hook must NOT start inside the directory that is about to go —
        // a process whose cwd is the doomed tree holds it open and makes the
        // reclaim's rename racy — and its environment is the ChildEnvironment
        // base: allow-listed values plus nothing, no credential keys, and
        // cowork's own reviewed PATH.
        setenv("TEARDOWN_TEST_LEAKED_SECRET", "must-not-travel", 1)
        defer { unsetenv("TEARDOWN_TEST_LEAKED_SECRET") }

        let marker = stage.appendingPathComponent("who-marker").path
        let witness = try hook("witness", body: """
            pwd > \(marker)
            env >> \(marker)
            """)
        let (record, directory) = try settledDeclared(argv: [witness, "{workspace}"])

        let fact = await runner().tearDown(record)

        #expect(fact.hook?.exit == 0)
        let spoken = (try? String(contentsOfFile: marker, encoding: .utf8)) ?? ""
        let cwd = spoken.split(separator: "\n").first.map(String.init) ?? ""
        #expect(URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
                    != directory.resolvingSymlinksInPath().path,
                "the hook does not start inside the directory it exists to remove")
        #expect(!spoken.contains("TEARDOWN_TEST_LEAKED_SECRET"),
                "an undeclared host variable never reaches the hook (ADR 006 clause 5)")
        #expect(spoken.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"),
                "the PATH is cowork's reviewed one, not the shell's")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `the workspace token substitutes whole-element into the hook argv`()
        async throws {
        let marker = stage.appendingPathComponent("token-marker").path
        let echoer = try hook("echoer", body: """
            printf '%s' "$1" > \(marker)
            """)
        let (record, directory) = try settledDeclared(argv: [echoer, "{workspace}"])

        _ = await runner().tearDown(record)

        let received = try? String(contentsOfFile: marker, encoding: .utf8)
        #expect(received == directory.path, """
            an element that IS the token becomes the recorded workspace path, whole — \
            the invocation grammar's own rule, and the only substitution teardown makes
            """)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
}
