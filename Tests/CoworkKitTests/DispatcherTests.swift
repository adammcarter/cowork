@testable import CoworkKit
import Foundation
import Testing

/// The dispatch-time contract, tested on the Dispatcher itself. Sources:
/// ADRs 003–029 and the pre-reset matrix; the rows live in
/// use-cases/dispatch-start.yml. Empty bodies are named, undone work.
///
/// A dispatch is a decision, so these tests stop where the decision does: at
/// the spawn the dispatcher asked for. Whether a real process comes to life is
/// GuardianRunTests' subject, not this suite's.
@Suite
struct DispatcherTests {
    private static let deletionCanary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    private struct ProvisioningFixture {
        let stage: URL
        let rootURL: URL
        let root: WorkspaceRoot

        init() throws {
            #expect(!FileManager.default.fileExists(atPath: DispatcherTests.deletionCanary.path))
            stage = FileManager.default.temporaryDirectory
                .appendingPathComponent("dispatcher-provisioning-\(UUID().uuidString)")
            rootURL = stage.appendingPathComponent("root", isDirectory: true)
            try FileManager.default.createDirectory(at: stage,
                                                    withIntermediateDirectories: false)
            root = try WorkspaceRoot(at: rootURL)
        }

        func rootEntries() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: rootURL.path).sorted()
        }

        func remove() {
            #expect(!FileManager.default.fileExists(atPath: DispatcherTests.deletionCanary.path))
            do {
                try FileManager.default.removeItem(at: stage)
            } catch {
                Issue.record("fixture cleanup failed: \(error)")
            }
            #expect(!FileManager.default.fileExists(atPath: stage.path))
            #expect(!FileManager.default.fileExists(atPath: DispatcherTests.deletionCanary.path))
        }
    }

    /// One CLI backend that takes its task on stdin — the smallest real row.
    static let helper = Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw)
    static let configuration = Configuration(backends: ["helper": helper])

    /// The syscalls, replaced by a ledger. A dispatch test's subject is what
    /// the dispatcher asked for, so the spawn is where the test stops — and
    /// what a worker is started WITH is read off this rather than off a
    /// process nobody wanted to run.
    let control = RecordingProcessControl()
    /// Deliveries the test decides. Nothing this worker does arrives until a
    /// test says it did, so a dispatch that has returned stays live until the
    /// test ends it — which is what makes "returns while the work is still
    /// running" assertable at all.
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry
    let dispatcher: Dispatcher

    private static let durableOrigin = DispatchOrigin(
        processID: 900,
        startedAt: ProcessStartTime(seconds: 41, microseconds: 73),
        launcherProcessID: 800,
        launcherCommand: "zsh",
        terminal: "ttys004",
        tmuxPane: "%17",
        workingDirectory: "/work/dispatcher")

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
        let processTable = DispatchOriginProcessTable([
            900: .init(seconds: 41, microseconds: 73, parentProcessID: 800,
                       command: "cowork", terminal: nil),
            800: .init(seconds: 30, microseconds: 1, parentProcessID: 1,
                       command: "zsh", terminal: "ttys004"),
            1: .init(seconds: 1, microseconds: 0, parentProcessID: 0,
                     command: "launchd", terminal: nil),
        ])
        dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                control: control, events: { [events] in events },
                                workspaces: WorkspacesStub(), originProcessID: 900,
                                readOriginProcess: { [processTable] in processTable.read($0) },
                                originEnvironment: ["TMUX_PANE": "%17"],
                                originWorkingDirectory: "/work/dispatcher")
    }

    private func provisioningDispatcher(
        rootedAt root: WorkspaceRoot,
        configuration: Configuration = Self.configuration,
        makeDispatchID: @escaping @Sendable () -> DispatchID = { DispatchID() }
    ) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry,
                   control: control, events: { [events] in events },
                   workspaces: FileSystemWorkspaces(), workspaceRoot: root,
                   makeDispatchID: makeDispatchID)
    }

    /// A dispatcher whose workspace resolution refuses everything it is given.
    private var dispatcherWithUnusableWorkspaces: Dispatcher {
        Dispatcher(configuration: Self.configuration, registry: registry,
                   control: control, events: { [events] in events },
                   workspaces: WorkspacesStub(resolvesTo: nil))
    }

    /// End every worker this test started, and wait until each dispatch is
    /// genuinely finished with.
    ///
    /// The exit notice is armed by the spawn and withheld until here, so every
    /// dispatch that returned is still live until a test asks for its ending.
    private func endEveryWorker(_ ids: [DispatchID], as status: Int32 = 0) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: status)
        }
        events.release()
        for id in ids {
            _ = await registry.wait(id, for: .seconds(5))
        }
    }

    // MARK: The identifier and the acknowledgement

    @Test func `returns an identifier and hands the task to the named backend`() async throws {
        let id = try await dispatcher.dispatch(task: "do the thing", backend: "helper",
                                               workspace: .unconfined)

        #expect(!id.value.isEmpty)
        #expect(control.spawns.map(\.invocation)
            == [Invocation.building("do the thing", with: Self.helper)])
        #expect(control.spawns.map(\.workspace) == [nil])
        #expect(control.spawns.first?.environment[ChildEnvironment.dispatchMark] == id.value,
                "the worker carries the mark of the dispatch it is doing (ADR 022 clause 7)")
    }

    @Test func `never mints the same identifier twice`() async throws {
        let first = try await dispatcher.dispatch(task: "one", backend: "helper",
                                                  workspace: .unconfined)
        let second = try await dispatcher.dispatch(task: "two", backend: "helper",
                                                   workspace: .unconfined)

        #expect(first != second)
    }

    @Test func `many concurrent dispatches all start, each with its own identifier`() async throws {
        let many = 50

        let ids = try await withThrowingTaskGroup(of: DispatchID.self) { group in
            for number in 1...many {
                group.addTask {
                    try await dispatcher.dispatch(
                        task: "task \(number)", backend: "helper", workspace: .unconfined)
                }
            }
            return try await group.reduce(into: Set<DispatchID>()) { $0.insert($1) }
        }

        #expect(ids.count == many, "every dispatch got its own identifier")
        #expect(control.spawns.count == many, "every dispatch started")
    }

    @Test func `returns while the work is still running`() async throws {
        // The whole point of the switch. While `dispatch` blocked for the
        // worker's life there was no moment at which a caller held an
        // identifier for live work — so `cancel`, `wait` and a second
        // concurrent dispatch had nothing to act on.
        //
        // Three claims, because each closes a different wrong version. Without
        // the elapsed check an implementation that still blocks passes; without
        // the spawn check one that returns an identifier and starts nothing
        // passes; without the live checks one that starts a worker and
        // immediately settles it passes while claiming work is finished that
        // has not begun.
        let started = ContinuousClock.now
        let id = try await dispatcher.dispatch(task: "long work", backend: "helper",
                                               workspace: .unconfined)
        let elapsed = ContinuousClock.now - started

        #expect(elapsed < .seconds(1), "the caller was not held for the worker")
        #expect(control.calls.contains(.spawn), "and a worker was actually started")

        let record = try #require(try await registry.record(id))
        #expect(record.state == .running,
                "the record says a worker holds the task — not queued, and not over")
        #expect(await registry.isLive(id),
                "and this process is still holding the worker it promised to own")
    }

    @Test func `writes the durable record before returning the identifier or spawning`() async throws {
        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .granted(path: "~/granted"))

        // What was put down BEFORE the work began, not what the store holds
        // now. The durable claim is that the dispatch was written down first,
        // so a crash mid-run leaves evidence rather than nothing.
        // DRIVER — the dispatcher record site. Full equality stays deliberate:
        // the write-ahead value and the child environment are separate wires.
        //
        // The snapshot revision is RE-DERIVED from this suite's own
        // configuration rather than pasted in as a digest, on the rule
        // `dispatcher.lineage` beside it already follows — and it is the
        // stronger of the two, because that one reads a property off the object
        // under test while this one recomputes from the test's own declared
        // input. It still fails on `nil`, on a planted literal, and on the
        // digest of any other configuration — which is every way this site can
        // be wrong. What it cannot see is a defect INSIDE the derivation, since
        // both sides call it; that is not this test's question, and it is asked
        // by `gives two differently configured servers two different
        // revisions` and by `TheSnapshotRevisionIdentifiesTheRowJourney`.
        //
        // A hard-coded `cw-snapshot-1-…` would answer that last one and buy it
        // with a golden value: the canonical rendering has legitimately grown
        // twice already, and every growth would fail this unrelated dispatch
        // test with a message about a digest nobody changed on purpose. What
        // gets pasted back in then is a ritual, not a check.
        #expect(records.writes == [DispatchRecord(
            id: id, backend: "helper", task: "work",
            workspace: ResolvedWorkspace(path: "/canonical/granted",
                                         identity: FileIdentity(device: 1, inode: 2)),
            lineage: dispatcher.lineage,
            configurationSnapshotRevision:
                Capabilities.snapshotRevision(of: Self.configuration),
            origin: Self.durableOrigin)],
            """
            the record names the identifier that was returned, the snapshot that authorised it, \
            and is born queued
            """)
        #expect(records.writes.first?.state == .queued,
                "durable before work begins, and saying the work has not begun")
    }

    @Test func `reports a persistence fault instead of acknowledging`() async {
        let dispatcher = Dispatcher(
            configuration: Self.configuration,
            registry: Registry(records: DispatchRecordsSpy(refuses: true), owner: Epoch.minted()),
            control: control, events: { [events] in events }, workspaces: WorkspacesStub())

        await #expect(throws: Dispatcher.Failure.fault(
            .persistence("\(DispatchRecordsSpy.Fault.cannotWrite)"))) {
            try await dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }
        #expect(control.calls.isEmpty, "nothing was started for a dispatch nobody could record")
    }

    @Test func `reports a spawn fault instead of acknowledging`() async {
        control.willRefuseToSpawn()

        await #expect(throws: Dispatcher.Failure.fault(
            .spawn("\(RecordingProcessControl.Fault.cannotSpawn)"))) {
            try await dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }
        #expect(records.records.count == 1,
                "the record stands: it is what reconciliation settles against")
    }

    @Test func `hands the backend's own ceiling down to the worker`() async throws {
        // Which deadline a dispatch actually gets is a decision the dispatcher
        // makes, and the ceiling is no longer visible at the spawn — the
        // guardian holds it and the registry enforces it. So it is asserted
        // where it now shows: a backend bounded in milliseconds ends timed out,
        // and a dispatcher that handed down the standing hour never would.
        let brisk = Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
                               bound: ExecutionBound(total: .milliseconds(50),
                                                     grace: .milliseconds(10)))
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": brisk]), registry: registry,
            control: control, events: { [events] in events }, workspaces: WorkspacesStub())

        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)
        _ = await registry.wait(id, for: .seconds(5))

        #expect(try await registry.record(id)?.state == .timedOut)
    }

    // MARK: Refusals, before any side effect

    @Test func `refuses an empty task`() async {
        await #expect(throws: Dispatcher.Failure.refused(.emptyTask)) {
            try await dispatcher.dispatch(task: "", backend: "helper", workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }

    @Test func `refuses an unknown backend and names the real options`() async {
        await #expect(throws: Dispatcher.Failure.refused(
            .noSuchBackend(named: "absent", configured: ["helper"]))) {
            try await dispatcher.dispatch(task: "work", backend: "absent", workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }

    @Test func `refuses a profile-masked backend`() async {
        // ADR 012 clause 6: profile filtering binds dispatch, so a masked
        // backend cannot be reached by naming it directly. ADR 011 clause 10:
        // it is not offered as an alternative either, so the refusal lists
        // only what this project can actually see.
        let masked = Configuration(
            backends: ["helper": Self.helper, "hidden": Self.helper],
            profiles: [Profile(name: "safe", members: [.cli("helper")])],
            selection: .selecting(["safe"]))
        let dispatcher = Dispatcher(configuration: masked, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())

        await #expect(throws: Dispatcher.Failure.refused(
            .maskedBackend(named: "hidden", visible: ["helper"]))) {
            try await dispatcher.dispatch(task: "work", backend: "hidden", workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }

    @Test func `refuses a backend it cannot run without pretending it is absent`() async {
        // The row is in the user's own configuration; answering "no such
        // backend" would have cowork denying something they can see. The
        // refusal names the reason instead.
        let declared = Configuration(
            backends: ["helper": Self.helper],
            unrunnableBackends: ["claude": "task_delivery = stdin_json_stream_user"])
        let dispatcher = Dispatcher(configuration: declared, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())

        await #expect(throws: Dispatcher.Failure.refused(.backendNotRunnable(
            named: "claude", because: "task_delivery = stdin_json_stream_user"))) {
            try await dispatcher.dispatch(task: "work", backend: "claude", workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }

    @Test func `a masked backend is not named among the real options`() async {
        // Otherwise the refusal for a typo leaks the existence of backends this
        // project was deliberately not given.
        let masked = Configuration(
            backends: ["helper": Self.helper, "hidden": Self.helper],
            profiles: [Profile(name: "safe", members: [.cli("helper")])],
            selection: .selecting(["safe"]))
        let dispatcher = Dispatcher(configuration: masked, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())

        await #expect(throws: Dispatcher.Failure.refused(
            .noSuchBackend(named: "helpr", configured: ["helper"]))) {
            try await dispatcher.dispatch(task: "work", backend: "helpr", workspace: .unconfined)
        }
    }

    @Test func `refuses interactive for a backend that cannot message`() async throws {
        // ADR 016 clause 4: an operation this build cannot perform is refused BY
        // NAME. `helper` declares no `[cli.helper.session]`, so it selects no
        // driver and holds no conversation — and what this refusal is defending
        // against is not a crash. It is the silent degradation where a caller
        // asks to talk, is handed an ordinary one-shot identifier, and waits for
        // a turn that is never coming.
        //
        // Asserted by CASE and not by the sentence, because the sentence is the
        // one part of a refusal that can be rewritten without changing what
        // happened: `sessionDriverNotReviewed` sends the user to fix a driver
        // name they never wrote, and a build that refused every interactive
        // dispatch alike would still say the word "interactive". Both pass a
        // prose check and neither is this rule.
        //
        // TWO ways to be unable to message and ONE rule, which is why they are
        // one test. A row that selects no driver and a row that selects a driver
        // nobody reviewed are both rows cowork cannot hold a conversation
        // against; what differs is only what the caller must go and fix, and
        // that is the entire reason the refusals are separate CASES rather than
        // separate rules. `cowork-session-v2` is the shape that matters here —
        // it is not a typo and it is not malformed, it is the plausible name a
        // syntax check passes. The registry is CLOSED (Session.swift), so
        // membership is what refuses it, and a build that admitted it would have
        // configuration selecting an unreviewed protocol: exactly the framing,
        // delimiter and success-string authorship the driver design exists to
        // keep out of a file.
        //
        // The three dispatches after them are what make this a rule and not a
        // blanket. Without the one-shot, a build that refused these rows
        // altogether passes; without the conversational row, a build that
        // refused interactive outright passes. Either one is cowork declining
        // work it can demonstrably do, and a refusal nobody can act on is worse
        // than the silence it replaced.
        let conversational = Descriptor(executable: "/bin/cat", arguments: [],
                                        taskDelivery: .stdinRaw,
                                        session: SessionSelection(driver: "cowork-session-v1"))
        let pretender = Descriptor(executable: "/bin/cat", arguments: [],
                                   taskDelivery: .stdinRaw,
                                   session: SessionSelection(driver: "cowork-session-v2"))
        let configuration = Configuration(backends: ["helper": Self.helper,
                                                     "talker": conversational,
                                                     "pretender": pretender])
        let dispatcher = Dispatcher(configuration: configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())

        await #expect(throws: Dispatcher.Failure.refused(
            .interactiveNotSupported(named: "helper"))) {
            try await dispatcher.dispatch(task: "talk me through it", backend: "helper",
                                          workspace: .unconfined, interactive: true)
        }
        await #expect(throws: Dispatcher.Failure.refused(
            .sessionDriverNotReviewed(named: "pretender", driver: "cowork-session-v2",
                                      reviewed: SessionDriver.reviewed.map(\.identifier)))) {
            try await dispatcher.dispatch(task: "talk me through it", backend: "pretender",
                                          workspace: .unconfined, interactive: true)
        }

        #expect(records.records.isEmpty,
                "a refused conversation still got an identifier and a durable record")
        #expect(control.calls.isEmpty, """
        a refusal came after the process seam had been touched. An empty `list` is not enough \
        to prove this: a build that spawned the worker, watched a session handshake fail and \
        then refused has already run the user's agent.
        """)

        let oneShot = try await dispatcher.dispatch(task: "do it once", backend: "helper",
                                                    workspace: .unconfined)
        let quietly = try await dispatcher.dispatch(task: "do it once", backend: "talker",
                                                    workspace: .unconfined)
        let talking = try await dispatcher.dispatch(task: "talk me through it", backend: "talker",
                                                    workspace: .unconfined, interactive: true)

        #expect(control.spawns.count == 3,
                "the refusal keys on messageability, not on these rows and not on the flag alone")
        #expect(try await registry.record(talking)?.session?.driver == .coworkSessionV1, """
        the accepted interactive dispatch froze no driver into its record, which is the same \
        silent degradation one step later: a conversation was asked for, and what was started \
        was a one-shot wearing its identifier.
        """)
        #expect(try await registry.record(quietly)?.session == nil, """
        a row that CAN hold a conversation was given one nobody asked for. The flag decides \
        this and the row never does — a promoted one-shot holds its worker's stdin open for a \
        turn that is not coming, against a worker that was going to read to EOF and exit.
        """)

        await endEveryWorker([oneShot, quietly, talking])
    }

    // `refuses standing instructions the backend cannot carry` was here, and it
    // has moved rather than gone: it is pinned by
    // `ABackendThatCannotCarryStandingRefusesItJourney`, which drives the real
    // binary. It cannot be written against `Dispatcher` from here — the refusal
    // is about an argument (`standing`) this build's `dispatch` does not take,
    // so a test naming it would not COMPILE, and a whole test target that does
    // not build takes the deliberate-failure baseline dark with it.

    @Test func `refuses an occupied worktree location`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let occupiedID = DispatchID(value: "d_OCCUPIED")
        let occupied = try fixture.root.provision(for: occupiedID)
        let occupant = occupied.path.appendingPathComponent("caller-owned")
        try "do not adopt or reset".write(to: occupant, atomically: true, encoding: .utf8)
        let dispatcher = provisioningDispatcher(rootedAt: fixture.root) { occupiedID }

        do {
            _ = try await dispatcher.dispatch(task: "work", backend: "helper",
                                              workspace: .provisioned)
            Issue.record("an occupied provisioned name was adopted")
            return
        } catch let failure as Dispatcher.Failure {
            #expect(failure.kind == "refused")
        } catch {
            Issue.record("unexpected error: \(error)")
        }

        #expect(records.records.isEmpty, "an occupied name never becomes a dispatch")
        #expect(control.calls.isEmpty, "an occupied name never reaches spawn")
        #expect(try String(contentsOf: occupant, encoding: .utf8) == "do not adopt or reset",
                "the existing directory is not adopted, emptied, or rolled back")
    }

    @Test(arguments: ["work\u{0}injected", "\u{0}", "trailing\u{0}"])
    func `refuses a NUL byte in the task`(task: String) async {
        await #expect(throws: Dispatcher.Failure.refused(.unrepresentableArgument)) {
            try await dispatcher.dispatch(task: task, backend: "helper", workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }

    @Test func `refuses a NUL byte in the backend name`() async {
        await #expect(throws: Dispatcher.Failure.refused(.unrepresentableArgument)) {
            try await dispatcher.dispatch(task: "work", backend: "helper\u{0}",
                                          workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }

    @Test func `a refusal leaves no record, no directory, no process`() async {
        await #expect(throws: Dispatcher.Failure.self) {
            try await dispatcher.dispatch(task: "", backend: "helper", workspace: .unconfined)
        }
        await #expect(throws: Dispatcher.Failure.self) {
            try await dispatcher.dispatch(task: "work", backend: "absent", workspace: .unconfined)
        }
        await #expect(throws: Dispatcher.Failure.self) {
            try await dispatcherWithUnusableWorkspaces.dispatch(
                task: "work", backend: "helper", workspace: .granted(path: "/gone"))
        }

        #expect(records.records.isEmpty)
        #expect(control.calls.isEmpty)
    }

    // MARK: The workspace grant

    @Test func `starts the worker in the workspace it was granted`() async throws {
        let granted = ResolvedWorkspace(path: "/canonical/granted",
                                        identity: FileIdentity(device: 1, inode: 2))

        _ = try await dispatcher.dispatch(task: "work", backend: "helper",
                                          workspace: .granted(path: "~/granted"))

        #expect(control.spawns.first?.workspace == granted,
                "the worker is given the resolved grant, not the path as typed")
    }

    @Test func `fails an unusable workspace before the task is disclosed`() async {
        await #expect(throws: Dispatcher.Failure.self) {
            try await dispatcherWithUnusableWorkspaces.dispatch(
                task: "work", backend: "helper", workspace: .granted(path: "/gone"))
        }
        #expect(control.calls.isEmpty, "nothing was told the task")
    }

    @Test func `records a null workspace as unconfined`() async throws {
        _ = try await dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)

        #expect(control.spawns.first?.workspace == nil,
                "unconfined stays unconfined — no directory is silently substituted")
    }

    @Test func `an unconfined workspace does not provision a directory`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let dispatcher = provisioningDispatcher(rootedAt: fixture.root)
        let rootBefore = try fixture.rootEntries()

        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)

        #expect(control.spawns.first?.workspace == nil,
                "unconfined applies no directory-changing action to the worker")
        #expect(records.writes.first?.workspace == nil,
                "the record remains explicit that cowork applied no workspace")
        #expect(try fixture.rootEntries() == rootBefore,
                "unconfined does not create a provisioned directory behind the caller's back")

        await endEveryWorker([id])
    }

    @Test func `reports the canonical workspace path, or null`() async throws {
        _ = try await dispatcher.dispatch(task: "confined", backend: "helper",
                                          workspace: .granted(path: "~/granted"))
        _ = try await dispatcher.dispatch(task: "unconfined", backend: "helper",
                                          workspace: .unconfined)

        #expect(records.records.map(\.workspace?.path) == ["/canonical/granted", nil],
                "the record says which directory, or says unconfined")
    }

    // MARK: The task is data

    // Every payload is shaped like an injection but harmless if one ever
    // landed: the point is that the task is not interpreted, and a test does
    // not need a destructive payload to prove that.
    @Test(arguments: [
        "--force",
        "-rf /tmp/cowork-must-not-exist",
        "; touch /tmp/cowork-must-not-exist",
        "$(touch /tmp/cowork-must-not-exist)",
        "`touch /tmp/cowork-must-not-exist`",
        "one two three",
        "a'b\"c",
        "--config /tmp/cowork-must-not-exist",
    ])
    func `passes the task as data, never as a command, flag, or extra argument`(
        task: String
    ) async throws {
        let id = try await dispatcher.dispatch(task: task, backend: "helper",
                                               workspace: .unconfined)

        #expect(control.spawns.map(\.invocation)
            == [Invocation.building(task, with: Self.helper)],
            "the command is untouched and the task arrives whole")
        #expect(control.spawns.map(\.workspace) == [nil])
        #expect(control.spawns.first?.environment[ChildEnvironment.dispatchMark] == id.value)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"),
                "every payload names this path, so its existence means one was interpreted")
    }

    // MARK: What the child is born with

//: @use-case:dispatch.start.a_missing_credential_stops_before_the_task_is_disclosed
    /// CLI half of ADR 006 clause 9: a missing credential stops before the
    /// process seam is touched at all — no spawn, no record, no task disclosure.
    @Test func `stops before task disclosure when a credential is missing`() async {
        let reference = CredentialReference(form: .environment, name: "ABSENT_KEY")
        let row = Descriptor(
            executable: "/bin/cat",
            arguments: [],
            taskDelivery: .stdinRaw,
            credential: reference,
            credentialEnvironmentKey: "HELPER_TOKEN"
        )
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": row]),
            registry: registry,
            control: control,
            events: { [events] in events },
            workspaces: WorkspacesStub(),
            credentials: EnvironmentCredentials(environment: [:])
        )

        await #expect(throws: Dispatcher.Failure.refused(
            .credentialUnresolvable(named: "helper", reference: reference)
        )) {
            try await dispatcher.dispatch(task: "work", backend: "helper",
                                          workspace: .unconfined)
        }
        #expect(control.calls.isEmpty, "nothing was told the task")
        #expect(records.records.isEmpty, "a refused dispatch leaves no record")
    }
//: @use-case:end dispatch.start.a_missing_credential_stops_before_the_task_is_disclosed

    /// ADR 006 clause 9 / ADR 032: "you never set this" and "the key is there
    /// and cowork could not use it" must stay different observations — they
    /// have different fixes, and collapsing them is a false statement.
    @Test func `reports a credential source fault rather than absence`() async {
        let reference = CredentialReference(form: .environment, name: "FAULTY_KEY")
        let fault = CredentialFault.unavailable("credential store unreadable")
        let row = Descriptor(
            executable: "/bin/cat",
            arguments: [],
            taskDelivery: .stdinRaw,
            credential: reference,
            credentialEnvironmentKey: "HELPER_TOKEN"
        )
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": row]),
            registry: registry,
            control: control,
            events: { [events] in events },
            workspaces: WorkspacesStub(),
            credentials: FaultingCredentials(fault: fault)
        )

        await #expect(throws: Dispatcher.Failure.refused(
            .credentialSourceFaulted(named: "helper", reference: reference, fault: fault)
        )) {
            try await dispatcher.dispatch(task: "work", backend: "helper",
                                          workspace: .unconfined)
        }
        #expect(control.calls.isEmpty, "nothing was told the task")
        #expect(records.records.isEmpty, "a refused dispatch leaves no record")
    }

    /// The resolved value arrives under the declared destination key, and the
    /// value itself is absent from every other observed surface of the
    /// dispatch (argv, record, diagnostics) — ADR 006 clause 4.
    @Test func `resolved credential reaches the child under the declared key and nowhere else`() async throws {
        let sentinel = "s3nt1nel-not-a-real-secret"
        let reference = CredentialReference(form: .environment, name: "PRESENT_KEY")
        let row = Descriptor(
            executable: "/bin/cat",
            arguments: [],
            taskDelivery: .stdinRaw,
            credential: reference,
            credentialEnvironmentKey: "HELPER_TOKEN"
        )
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": row]),
            registry: registry,
            control: control,
            events: { [events] in events },
            workspaces: WorkspacesStub(),
            credentials: EnvironmentCredentials(environment: ["PRESENT_KEY": sentinel])
        )

        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)

        #expect(control.spawns.first?.environment["HELPER_TOKEN"] == sentinel,
                "the secret must arrive under the declared destination key")

        let spawn = try #require(control.spawns.first)
        #expect(!spawn.invocation.executable.contains(sentinel),
                "the secret must not leak into the executable path")
        #expect(spawn.invocation.arguments.allSatisfy { !$0.contains(sentinel) },
                "the secret must not leak into argv")
        if let stdin = spawn.invocation.stdin,
           let body = String(data: stdin, encoding: .utf8) {
            #expect(!body.contains(sentinel), "the secret must not leak onto stdin")
        }

        let written = try #require(records.writes.first)
        #expect(!written.task.contains(sentinel),
                "the secret must not enter the record's task")
        #expect(!"\(written)".contains(sentinel),
                "the secret must not enter the record or its diagnostics")

        await endEveryWorker([id])
    }

    /// Second lock on ADR 006 clause 6: a credential's *destination* key is a
    /// child-env write. If that key is execution-sensitive (PATH, DYLD_*, LD_*,
    /// COWORK_*, …), writing the secret would poison what code the child loads
    /// and which program runs. Refuse — do not drop — so the cause is named
    /// rather than leaving the worker running without the secret it was
    /// configured to receive. `ChildEnvironment.isProtected` is the shared rule;
    /// Configuration is the first lock, this is the dispatch-path lock.
    @Test(arguments: [
        "PATH",
        "HOME",
        "USER",
        "LANG",
        "LD_PRELOAD",
        "DYLD_INSERT_LIBRARIES",
        "COWORK_DISPATCH_ID",
    ])
    func `refuses a credential destined for a protected variable`(
        destination: String
    ) async {
        let reference = CredentialReference(form: .environment, name: "PRESENT_KEY")
        let row = Descriptor(
            executable: "/bin/cat",
            arguments: [],
            taskDelivery: .stdinRaw,
            credential: reference,
            credentialEnvironmentKey: destination
        )
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": row]),
            registry: registry,
            control: control,
            events: { [events] in events },
            workspaces: WorkspacesStub(),
            credentials: EnvironmentCredentials(environment: ["PRESENT_KEY": "s3nt1nel-not-a-real-secret"])
        )

        do {
            _ = try await dispatcher.dispatch(task: "work", backend: "helper",
                                              workspace: .unconfined)
            Issue.record("dispatch succeeded with credential destined for protected \(destination)")
            return
        } catch let failure as Dispatcher.Failure {
            #expect(failure.kind == "refused")
        } catch {
            Issue.record("unexpected error: \(error)")
        }

        #expect(control.calls.isEmpty,
                "no child was born with a poisoned \(destination)")
        #expect(records.records.isEmpty, "a refused dispatch leaves no record")
    }

    /// ADR 006 clause 3: a follow-up is a new dispatch and resolves its
    /// credential afresh. Clause 9: a missing credential fails before launch.
    /// The parent may have resolved fine; the follow-up must re-check and refuse
    /// when the secret has gone, without spawning or writing a new record.
    @Test func `resolves a follow up's credential afresh and refuses when it has gone`() async throws {
        let reference = CredentialReference(form: .environment, name: "PRESENT_KEY")
        let continuing = Descriptor(
            executable: "/bin/cat",
            arguments: [],
            taskDelivery: .stdinRaw,
            continuationField: "session_id",
            resumeArguments: ["--resume", "{resume}"],
            credential: reference,
            credentialEnvironmentKey: "HELPER_TOKEN"
        )
        let credentials = CredentialThatDisappears(secret: "s3nt1nel-not-a-real-secret")
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": continuing]),
            registry: registry,
            control: control,
            events: { [events] in events },
            workspaces: WorkspacesStub(),
            credentials: credentials
        )

        let parent = try await dispatcher.dispatch(task: "first", backend: "helper",
                                                   workspace: .unconfined)
        let standardOutput = try #require(events.armedDescriptors.first)
        events.offer(Data(#"{"session_id":"H-CREDENTIAL-GONE"}"#.utf8), on: standardOutput)
        control.markExited(control.lastSpawned, status: 0)
        events.release()
        _ = await registry.wait(parent, for: .seconds(5))

        let spawnsBeforeFollowUp = control.spawns.count
        let recordsBeforeFollowUp = records.records.count

        // Exact case, not only kind == "refused": without the follow-up gate the
        // launch would either succeed or fail later as a fingerprint change, and
        // both of those are different observations than "credential gone".
        await #expect(throws: Dispatcher.Failure.refused(
            .credentialUnresolvable(named: "helper", reference: reference)
        )) {
            try await dispatcher.followUp(parent.value, task: "continue")
        }

        #expect(control.spawns.count == spawnsBeforeFollowUp,
                "a follow-up that loses its credential must not launch")
        #expect(records.records.count == recordsBeforeFollowUp,
                "a refused follow-up leaves no new record")
    }

    // MARK: Standing instructions, worktrees

    // `delivers standing instructions verbatim` was here, and it has moved for
    // the same reason as its neighbour above: the prose arrives as a `standing`
    // argument this build's `dispatch` does not take. It is pinned by
    // `TheWorkerIsHandedThePathAndTheProseIsVerbatimJourney`, which asserts on
    // the WORKER'S OWN argv and on the bytes at the carrier — neither of which
    // a dispatcher-level test could reach anyway, and both of which round 4
    // says are the claims that matter.

    @Test func `provisions a fresh worktree before the worker starts`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let dispatcher = provisioningDispatcher(rootedAt: fixture.root)

        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .provisioned)

        let spawn = try #require(control.spawns.first)
        let workspace = try #require(spawn.workspace)
        let written = try #require(records.writes.first)
        #expect(workspace.path == fixture.rootURL.appendingPathComponent(id.value).path)
        #expect(spawn.workspaceWasDirectoryBeforeSpawn == true,
                "the provisioned directory exists before spawn is attempted")
        #expect(spawn.workspaceWasEmptyBeforeSpawn == true,
                "the worker starts in a fresh empty directory")
        #expect(written.workspace == workspace,
                "the record carries the directory handed to the worker")
        #expect(FileManager.default.fileExists(atPath: workspace.path))

        await endEveryWorker([id])
    }

    @Test func `status reads the provisioned path from the dispatch record`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let dispatcher = provisioningDispatcher(rootedAt: fixture.root)

        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .provisioned)

        let handedToWorker = try #require(control.spawns.first?.workspace)
        let reported = try Status(records: records).of(id)
        #expect(reported.workspace == handedToWorker,
                "status projects the provisioned path recorded at dispatch")

        await endEveryWorker([id])
    }

    @Test func `never gives one provisioned worktree to two dispatches`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let dispatcher = provisioningDispatcher(rootedAt: fixture.root)

        async let first = dispatcher.dispatch(task: "one", backend: "helper",
                                              workspace: .provisioned)
        async let second = dispatcher.dispatch(task: "two", backend: "helper",
                                               workspace: .provisioned)
        let ids = try await [first, second]

        let spawns = control.spawns
        let paths = spawns.compactMap(\.workspace?.path)
        #expect(spawns.count == 2)
        try #require(paths.count == 2, "both workers receive a provisioned directory")
        #expect(Set(paths).count == 2, "each dispatch owns a distinct directory")
        #expect(paths.allSatisfy {
            URL(fileURLWithPath: $0).deletingLastPathComponent().standardizedFileURL
                == fixture.rootURL.standardizedFileURL
        })
        #expect(spawns.allSatisfy { $0.workspaceWasDirectoryBeforeSpawn == true })
        #expect(spawns.allSatisfy { $0.workspaceWasEmptyBeforeSpawn == true })
        #expect(Set(records.writes.compactMap(\.workspace?.path)) == Set(paths),
                "each record names its own worker's directory")

        await endEveryWorker(ids)
    }

    @Test func `a follow up inherits a provisioned parent's resolved workspace`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let continuing = Descriptor(
            executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
            continuationField: "session_id", resumeArguments: ["--resume", "{resume}"])
        let dispatcher = provisioningDispatcher(
            rootedAt: fixture.root,
            configuration: Configuration(backends: ["helper": continuing]))

        let parent = try await dispatcher.dispatch(task: "first", backend: "helper",
                                                   workspace: .provisioned)
        let parentWorkspace = try #require(records.writes.first?.workspace)
        let standardOutput = try #require(events.armedDescriptors.first)
        events.offer(Data(#"{"session_id":"H-PROVISIONED"}"#.utf8), on: standardOutput)
        control.markExited(control.lastSpawned, status: 0)
        events.release()
        _ = await registry.wait(parent, for: .seconds(5))
        let rootBeforeFollowUp = try fixture.rootEntries()

        let child = try await dispatcher.followUp(parent.value, task: "continue")
        let childWorkspace = try #require(control.spawns.last?.workspace)
        let childRecord = try #require(records.writes.last)

        #expect(child != parent, "a follow up is a fresh dispatch, never an amendment")
        #expect(childWorkspace == parentWorkspace,
                "the child inherits the resolved absolute grant recorded by its parent")
        #expect(childRecord.workspace == parentWorkspace,
                "the child records the same resolved path and identity")
        #expect(try fixture.rootEntries() == rootBeforeFollowUp,
                "following up creates no second provisioned directory")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        #expect(fixture.root.sweep().isEmpty,
                "a live provisioned parent and its granted child leave no sweep work")
        #expect(try fixture.rootEntries() == rootBeforeFollowUp,
                "the sweep leaves the inherited workspace untouched")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))

        control.markExited(control.lastSpawned, status: 0)
        events.release()
        _ = await registry.wait(child, for: .seconds(5))
    }

//: @use-case:dispatch.workspace.a_refusal_before_the_worker_starts_leaves_nothing_behind
    @Test func `a spawn refusal rolls a provisioned worktree back without hiding its cause`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let dispatcher = provisioningDispatcher(rootedAt: fixture.root)
        control.willRefuseToSpawn()
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))

        await #expect(throws: Dispatcher.Failure.fault(
            .spawn("\(RecordingProcessControl.Fault.cannotSpawn)"))) {
            try await dispatcher.dispatch(task: "work", backend: "helper",
                                          workspace: .provisioned)
        }

        let provisioned = try #require(records.writes.first?.workspace)
        #expect(provisioned.path.hasPrefix(fixture.rootURL.standardizedFileURL.path + "/"))
        #expect(!FileManager.default.fileExists(atPath: provisioned.path),
                "rollback removes the directory created for a worker that never existed")
        #expect(control.spawns.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `an endpoint refuses provisioning before creating anything`() async throws {
        let fixture = try ProvisioningFixture()
        defer { fixture.remove() }
        let endpoint = Configuration(
            backends: ["helper": Self.helper],
            providers: ["omlx": Provider(baseURL: "http://127.0.0.1:1")]
        )
        let dispatcher = provisioningDispatcher(rootedAt: fixture.root,
                                                 configuration: endpoint)
        let rootBefore = try fixture.rootEntries()

        await #expect(throws: Dispatcher.Failure.refused(
            .workspaceMeansNothingToAModel(named: "omlx/qwen")
        )) {
            try await dispatcher.dispatch(task: "work", backend: "omlx/qwen",
                                          workspace: .provisioned)
        }

        #expect(records.records.isEmpty, "a refused endpoint dispatch has no identifier or record")
        #expect(control.calls.isEmpty, "an endpoint refusal never reaches the process seam")
        #expect(try fixture.rootEntries() == rootBefore,
                "the endpoint refusal creates no provisioned directory")
    }

    // MARK: Transports, snapshot, station, lineage

    @Test func `relays an endpoint dispatch with no local agent process`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let endpoint = try RespondingEndpointListener()
        defer {
            endpoint.close()
            #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        }
        let configuration = Configuration(
            backends: ["helper": Self.helper],
            providers: ["omlx": Provider(baseURL: "http://127.0.0.1:\(endpoint.port)")])
        let dispatcher = Dispatcher(configuration: configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())

        let id = try await dispatcher.dispatch(task: "name the smallest prime",
                                               backend: "omlx/qwen",
                                               workspace: .unconfined)
        guard endpoint.waitForRequest(number: 1) else {
            Issue.record("the endpoint relay did not send its one request to the provider")
            return
        }
        endpoint.respondToNextRequest()
        let terminal = try #require(await registry.wait(id, for: .seconds(5)),
                                    "the endpoint dispatch never reached an ending")
        let admitted = try #require(try records.record(id),
                                    "the returned endpoint identifier has no dispatch record")

        #expect(control.calls.isEmpty, """
        a model backend reached the process seam. There is no process image in a provider row.
        """)
        #expect(admitted.id == id, """
        the identifier returned for the endpoint dispatch does not name a stored record.
        """)
        #expect(admitted.route == .provider(name: "omlx", model: "qwen"), """
        the endpoint record lost the provider and model route that actually served it: \
        \(admitted.route)
        """)
        #expect(terminal.state == .succeeded
                && terminal.verdict == Verdict(state: .succeeded,
                                               diagnostics: ["endpoint.finish=stop"],
                                               strength: .finishReasonOnly), """
        the endpoint answered with finish_reason=stop, but the dispatch did not carry that \
        observed ending as its succeeded verdict: state=\(terminal.state), \
        verdict=\(String(describing: terminal.verdict))
        """)
    }

    @Test func `serves every dispatch from the snapshot it was born with`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let configurationFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("dispatcher-snapshot-\(UUID().uuidString).toml")
        defer {
            do {
                try FileManager.default.removeItem(at: configurationFile)
            } catch {
                Issue.record("snapshot fixture cleanup failed: \(error)")
            }
            #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        }
        let endpoint = try RespondingEndpointListener()
        defer { endpoint.close() }

        let original = """
        [cli.helper]
        executable = "/bin/cat"
        args = []
        task_delivery = "stdin_raw"

        [provider.omlx]
        base_url = "http://127.0.0.1:\(endpoint.port)"
        kind = "openai_compatible"
        """
        let changed = """
        [cli.helper]
        executable = "/bin/cat"
        args = []
        task_delivery = "stdin_raw"
        """
        try original.write(to: configurationFile, atomically: true, encoding: .utf8)

        let bornConfiguration = try Configuration.read(contentsOf: configurationFile.path)
        let bornRecords = DispatchRecordsSpy()
        let bornRegistry = Registry(records: bornRecords, owner: Epoch.minted())
        let bornControl = RecordingProcessControl()
        let bornEvents = RecordingProcessEventSource()
        let bornDispatcher = Dispatcher(
            configuration: bornConfiguration, registry: bornRegistry, control: bornControl,
            events: { [bornEvents] in bornEvents }, workspaces: WorkspacesStub())

        let first = try await bornDispatcher.dispatch(task: "first request",
                                                      backend: "omlx/qwen",
                                                      workspace: .unconfined)
        guard endpoint.waitForRequest(number: 1) else {
            Issue.record("the first endpoint dispatch never became observably in flight")
            return
        }
        let inFlight = try #require(try bornRecords.record(first),
                                    "the in-flight endpoint dispatch has no record")
        #expect(inFlight.state == .running, """
        the provider has received the first request, but the dispatch is not recorded as running.
        """)

        try changed.write(to: configurationFile, atomically: true, encoding: .utf8)

        let changedConfiguration = try Configuration.read(contentsOf: configurationFile.path)
        let changedRecords = DispatchRecordsSpy()
        let changedRegistry = Registry(records: changedRecords, owner: Epoch.minted())
        let changedControl = RecordingProcessControl()
        let changedEvents = RecordingProcessEventSource()
        let changedDispatcher = Dispatcher(
            configuration: changedConfiguration, registry: changedRegistry,
            control: changedControl, events: { [changedEvents] in changedEvents },
            workspaces: WorkspacesStub())
        await #expect(throws: Dispatcher.Failure.refused(
            .noSuchBackend(named: "omlx/qwen", configured: ["helper"])
        )) {
            try await changedDispatcher.dispatch(task: "control request",
                                                 backend: "omlx/qwen",
                                                 workspace: .unconfined)
        }
        await changedRegistry.shutdown()

        endpoint.respondToNextRequest()
        let firstEnding = try #require(await bornRegistry.wait(first, for: .seconds(5)),
                                       "the in-flight dispatch did not finish from its birth snapshot")
        #expect(firstEnding.state == .succeeded
                && firstEnding.verdict?.diagnostics == ["endpoint.finish=stop"], """
        rewriting the source file disturbed a dispatch already in flight against the original \
        provider: state=\(firstEnding.state), verdict=\(String(describing: firstEnding.verdict))
        """)

        let second = try await bornDispatcher.dispatch(task: "second request",
                                                       backend: "omlx/qwen",
                                                       workspace: .unconfined)
        guard endpoint.waitForRequest(number: 2) else {
            Issue.record("""
            the dispatcher born from config A did not send a second request after config B \
            removed its provider
            """)
            return
        }
        endpoint.respondToNextRequest()
        let secondEnding = try #require(await bornRegistry.wait(second, for: .seconds(5)), """
        the same live dispatcher stopped serving the provider after its source file changed
        """)
        #expect(secondEnding.state == .succeeded
                && secondEnding.verdict?.diagnostics == ["endpoint.finish=stop"], """
        a second dispatch on the same live dispatcher did not resolve the provider from the \
        snapshot that dispatcher was born with: state=\(secondEnding.state), \
        verdict=\(String(describing: secondEnding.verdict))
        """)
    }

    // REMOVED 2026-08-13. This marker demanded ADR 029 clause 9 — a top-level
    // dispatch surviving its client's disconnection — and that clause is now
    // SUPERSEDED by the owner's ruling that closing a client ends the work it
    // started and cowork leaves no orphans.
    //
    // It was not unbuilt work. It asserted the OPPOSITE of what the product
    // does and of what the owner wants, so building it would have been the
    // defect. `main.swift`'s shutdown barrier already ends every live dispatch
    // when the server completes; ADR 022 clause 2 is restored to match.
    //
    // This was the only `unimplemented()` in the suite and the single expected
    // failure every gate was read against for weeks. The signature is now zero
    // failures, and any red is a real one.

    @Test func `settles a record whose process never came to exist`() async throws {
        // A record left running forever is the worst ending there is: nothing
        // will ever come back to finish it, and `status` would report a
        // dispatch in flight that never existed.
        control.willRefuseToSpawn()

        await #expect(throws: Dispatcher.Failure.self) {
            try await dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }

        let record = try #require(records.records.first)
        #expect(record.state == .failed, "the failure to start IS the ending")
        #expect(record.verdict?.diagnostics.contains("launch.failed") == true)
    }

    // MARK: Running the work, and saying what it came to — S5

    @Test func `settles the record as succeeded when the worker exits zero`() async throws {
        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)
        await endEveryWorker([id], as: 0)

        let record = try #require(try await registry.record(id))
        #expect(record.state == .succeeded)
        #expect(record.verdict == Verdict(state: .succeeded, strength: .exitCodeOnly))
    }

    @Test(arguments: [1, 2, 42, 127])
    func `settles the record as failed and carries the status`(status: Int32) async throws {
        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)
        await endEveryWorker([id], as: status)

        let record = try #require(try await registry.record(id))
        #expect(record.state == .failed)
        #expect(record.verdict?.diagnostics == ["cli.exit", "exit=\(status)"],
                "the measurement, in the caller's hands rather than diagnosed for them")
    }

    @Test func `a failing job is not a fault — the dispatch worked, the work did not`() async throws {
        // The distinction the whole lifecycle rests on. Cowork did its job
        // perfectly; the worker did not do its own. Throwing here would report
        // cowork as broken every time a task legitimately fails.
        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)
        await endEveryWorker([id], as: 1)

        #expect(!id.value.isEmpty, "an identifier comes back exactly as it does on success")
        #expect(try await registry.record(id)?.state == .failed)
    }

    @Test func `says so when the worker could not start AND the ending could not be recorded`() async {
        // Found by review. Reporting only the spawn would leave the caller
        // unaware that `status` is about to keep claiming a worker that never
        // existed is still running — the more serious of the two problems,
        // and the one they cannot discover from the message.
        let records = SettleRefusingRecords()
        let dispatcher = Dispatcher(
            configuration: Self.configuration,
            registry: Registry(records: records, owner: Epoch.minted()),
            control: control, events: { [events] in events }, workspaces: WorkspacesStub())
        control.willRefuseToSpawn()

        await #expect(throws: Dispatcher.Failure.fault(.spawnAndCouldNotRecord(
            spawn: "\(RecordingProcessControl.Fault.cannotSpawn)",
            persistence: "\(SettleRefusingRecords.Fault.cannotWrite)"))) {
            try await dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }
        #expect(records.records.first?.state == .launching,
                "and the record shows exactly the stranded state the message warns about")
    }

    @Test func `derives lineage and ignores forged attribution`() async throws {
        // DRIVER — Dispatcher, where a configured row and the accepting
        // server's derived lineage meet. Testing ChildEnvironment alone would
        // miss either record-site wiring or Guardian wiring.
        let derived = Lineage.derived(from: [
            "COWORK_DISPATCH_ID": "d_parent", "COWORK_ROOT_ID": "s_root",
        ])
        let forged = Descriptor(
            executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
            environment: ["COWORK_DISPATCH_ID": "d_forged",
                          "COWORK_ROOT_ID": "s_forged"])
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": forged]), registry: registry,
            control: control, events: { [events] in events }, workspaces: WorkspacesStub(),
            lineage: derived)

        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)
        let record = try #require(records.writes.first)
        let environment = try #require(control.spawns.first?.environment)

        #expect(record.lineage == Lineage(parent: "d_parent", root: "s_root"),
                "the record accepted attribution other than the host-derived pair")
        #expect(environment[ChildEnvironment.dispatchMark] == id.value,
                "the child does not carry its own dispatch identifier")
        #expect(environment[ChildEnvironment.rootMark] == "s_root",
                "the child does not carry the derived root")
        #expect(![record.lineage?.parent, record.lineage?.root].contains("d_forged")
                    && ![record.lineage?.parent, record.lineage?.root].contains("s_forged"),
                "forged attribution reached the durable record")
        #expect(!environment.values.contains("d_forged")
                    && !environment.values.contains("s_forged"),
                "forged attribution reached the spawned environment")
    }
}

/// A real loopback HTTP endpoint whose replies are released by the test.
///
/// Receiving the complete request is the deterministic in-flight boundary: a
/// test may change something after the request is on the wire, then let the
/// provider answer without racing a timer or a scheduler.
private final class RespondingEndpointListener: @unchecked Sendable {
    let port: Int

    private let listening: Int32
    private let condition = NSCondition()
    private let serving = DispatchGroup()
    private var activeConnection: Int32?
    private var requestsReceived = 0
    private var responsesAllowed = 0
    private var isClosed = false

    init() throws {
        let opened = socket(AF_INET, SOCK_STREAM, 0)
        guard opened >= 0 else { throw Fault.noSocket }
        listening = opened

        var reuse: Int32 = 1
        setsockopt(opened, SOL_SOCKET, SO_REUSEADDR, &reuse,
                   socklen_t(MemoryLayout<Int32>.size))
        var wanted = sockaddr_in()
        wanted.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        wanted.sin_family = sa_family_t(AF_INET)
        wanted.sin_port = 0
        wanted.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &wanted) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(opened, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(opened, 8) == 0 else {
            _ = Darwin.close(opened)
            throw Fault.noSocket
        }

        var given = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &given) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(opened, $0, &length)
            }
        }
        guard named == 0 else {
            _ = Darwin.close(opened)
            throw Fault.noSocket
        }
        port = Int(UInt16(bigEndian: given.sin_port))

        serving.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            serve()
            serving.leave()
        }
    }

    /// Liveness, not latency. This bound exists so a wedged test fails instead
    /// of hanging; it asserts NOTHING about how fast cowork relays. Five seconds
    /// was the first choice and it flaked. The relay itself takes twelve
    /// milliseconds when the test runs alone. So the number is large enough that
    /// only a genuine hang reaches it, and raising it weakens no claim, because
    /// the claim is that the request ARRIVES rather than that it arrives
    /// quickly.
    ///
    /// This comment used to say the process was DESCHEDULED for six to fourteen
    /// seconds at a stretch. That was the wrong reading of a real measurement,
    /// and it was wrong in a way that hid the fix from two rounds of work.
    /// What the suite is doing is BLOCKING ON THE DEVICE. Every record
    /// generation flushes with `F_FULLFSYNC` four times
    /// (`FileSystemDispatchRecords.swift:771-813`, `flush()` at `:852-858`),
    /// and on macOS that empties the whole drive's write cache and waits for
    /// the hardware to acknowledge it — so concurrent callers queue AT THE
    /// DEVICE rather than proceeding side by side. A one-shot dispatch walks
    /// queued → launching → running → settled, which is sixteen to twenty
    /// whole-device barriers per journey, each waiting behind every other
    /// process's dirty data. That is I/O wait, and it is why the factor is
    /// measured in hundreds rather than the small multiple a starved scheduler
    /// would give. `FileSystemDispatchRecords.swift:839-845` prices it in the
    /// product's own words.
    ///
    /// The two look identical from outside — a thread parked in
    /// `fcntl(F_FULLFSYNC)` and one that lost its core are both simply not
    /// running — which is how the misreading survived. The distinction is worth
    /// keeping because it decides the repair: descheduling says wait longer,
    /// and a device barrier says stop measuring wall time, because the clock is
    /// timing the machine's queue depth rather than anything the test claims.
    func waitForRequest(number: Int, timeout: TimeInterval = 120) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        condition.lock()
        defer { condition.unlock() }
        while requestsReceived < number, !isClosed {
            guard condition.wait(until: deadline) else { break }
        }
        return requestsReceived >= number
    }

    func respondToNextRequest() {
        condition.lock()
        responsesAllowed += 1
        condition.broadcast()
        condition.unlock()
    }

    func close() {
        condition.lock()
        guard !isClosed else {
            condition.unlock()
            return
        }
        isClosed = true
        if let activeConnection {
            _ = Darwin.shutdown(activeConnection, SHUT_RDWR)
        }
        _ = Darwin.shutdown(listening, SHUT_RDWR)
        condition.broadcast()
        condition.unlock()

        _ = Darwin.close(listening)
        serving.wait()
    }

    private func serve() {
        while true {
            let connection = accept(listening, nil, nil)
            guard connection >= 0 else { return }

            var noBrokenPipe: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &noBrokenPipe,
                       socklen_t(MemoryLayout<Int32>.size))
            condition.lock()
            if isClosed {
                condition.unlock()
                _ = Darwin.close(connection)
                return
            }
            activeConnection = connection
            condition.unlock()

            serve(connection)

            condition.lock()
            activeConnection = nil
            let done = isClosed
            condition.unlock()
            _ = Darwin.close(connection)
            if done { return }
        }
    }

    private func serve(_ connection: Int32) {
        guard readCompleteRequest(from: connection) else { return }

        condition.lock()
        requestsReceived += 1
        condition.broadcast()
        while responsesAllowed == 0, !isClosed {
            condition.wait()
        }
        guard !isClosed else {
            condition.unlock()
            return
        }
        responsesAllowed -= 1
        condition.unlock()

        sendAll(Self.response, to: connection)
    }

    private func readCompleteRequest(from connection: Int32) -> Bool {
        let separator = Data("\r\n\r\n".utf8)
        var request = Data()
        var expectedBytes: Int?
        var buffer = [UInt8](repeating: 0, count: 4096)

        while expectedBytes.map({ request.count < $0 }) ?? true {
            let received = buffer.withUnsafeMutableBytes {
                Darwin.recv(connection, $0.baseAddress, $0.count, 0)
            }
            guard received > 0 else { return false }
            request.append(contentsOf: buffer.prefix(received))

            if expectedBytes == nil, let end = request.range(of: separator) {
                let headers = String(decoding: request[..<end.lowerBound], as: UTF8.self)
                let contentLength = headers.components(separatedBy: "\r\n")
                    .first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst("content-length:".count)
                        .trimmingCharacters(in: .whitespaces)) } ?? 0
                expectedBytes = end.upperBound + contentLength
            }
        }
        return true
    }

    private func sendAll(_ response: Data, to connection: Int32) {
        response.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            var sent = 0
            while sent < bytes.count {
                let written = Darwin.send(connection, start.advanced(by: sent),
                                          bytes.count - sent, 0)
                guard written > 0 else { return }
                sent += written
            }
        }
    }

    private static let response: Data = {
        let body = Data(#"{"choices":[{"message":{"role":"assistant","content":"two"},"finish_reason":"stop"}]}"#.utf8)
        let headers = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: application/json\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Connection: close\r\n\r\n"
        var response = Data(headers.utf8)
        response.append(body)
        return response
    }()

    enum Fault: Error { case noSocket }
}

/// A credentials source that always faults. Absence is `nil`; a source fault is
/// a throw — these must stay distinct observations (ADR 006 clause 9 / ADR 032).
private struct FaultingCredentials: Credentials {
    let fault: CredentialFault

    func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
        throw fault
    }
}

/// Test double: supplies a secret once, then absence. Lets a parent resolve
/// while its follow-up sees the credential gone (ADR 006 clause 3).
private final class CredentialThatDisappears: Credentials, @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int
    private let secret: String

    init(secret: String, supplies: Int = 1) {
        self.secret = secret
        self.remaining = supplies
    }

    func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard remaining > 0 else { return nil }
        remaining -= 1
        return secret
    }
}
