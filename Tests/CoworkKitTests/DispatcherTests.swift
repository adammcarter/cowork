import CoworkKit
import Foundation
import Testing

/// The dispatch-time contract, tested on the Dispatcher itself. Sources:
/// ADRs 003–029 and the pre-reset matrix; the rows live in
/// use-cases/dispatch-start.yml. Empty bodies are named, undone work.
///
/// A dispatch is a decision, so these tests stop where the decision does: at
/// the spawn the dispatcher asked for. Whether a real process comes to life is
/// ProcessSpawnerTests' subject, not this suite's.
@Suite
struct DispatcherTests {
    /// One CLI backend that takes its task on stdin — the smallest real row.
    static let helper = Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw)
    static let configuration = Configuration(backends: ["helper": helper])

    let spawner = SpawnerSpy()
    let records = DispatchRecordsSpy()
    let dispatcher: Dispatcher

    init() {
        dispatcher = Dispatcher(configuration: Self.configuration, records: records,
                                spawner: spawner, workspaces: WorkspacesStub())
    }

    /// A dispatcher whose workspace resolution refuses everything it is given.
    private var dispatcherWithUnusableWorkspaces: Dispatcher {
        Dispatcher(configuration: Self.configuration, records: records,
                   spawner: spawner, workspaces: WorkspacesStub(resolvesTo: nil))
    }

    // MARK: The identifier and the acknowledgement

    @Test func `returns an identifier and hands the task to the named backend`() throws {
        let id = try dispatcher.dispatch(task: "do the thing", backend: "helper", workspace: .unconfined)

        #expect(!id.value.isEmpty)
        #expect(spawner.spawns == [SpawnerSpy.Run(
            invocation: Invocation.building("do the thing", with: Self.helper), workspace: nil,
            bound: .default, mark: id)],
            "the worker carries the mark of the dispatch it is doing (ADR 022 clause 7)")
    }

    @Test func `never mints the same identifier twice`() throws {
        let first = try dispatcher.dispatch(task: "one", backend: "helper", workspace: .unconfined)
        let second = try dispatcher.dispatch(task: "two", backend: "helper", workspace: .unconfined)

        #expect(first != second)
    }

    @Test func `many concurrent dispatches all start, each with its own identifier`() async throws {
        let many = 50

        let ids = try await withThrowingTaskGroup(of: DispatchID.self) { group in
            for number in 1...many {
                group.addTask {
                    try dispatcher.dispatch(
                        task: "task \(number)", backend: "helper", workspace: .unconfined)
                }
            }
            return try await group.reduce(into: Set<DispatchID>()) { $0.insert($1) }
        }

        #expect(ids.count == many, "every dispatch got its own identifier")
        #expect(spawner.spawns.count == many, "every dispatch started")
    }

    @Test func `returns while the work is still running`() { unimplemented() }

    @Test func `writes the durable record before returning the identifier or spawning`() throws {
        let id = try dispatcher.dispatch(task: "work", backend: "helper",
                                         workspace: .granted(path: "~/granted"))

        // What was put down BEFORE the work began, not what the store holds
        // now — by the time this call returns the record has already settled.
        // The durable claim is that the dispatch was written as running first,
        // so a crash mid-run leaves evidence rather than nothing.
        #expect(records.writes == [DispatchRecord(
            id: id, backend: "helper", task: "work",
            workspace: ResolvedWorkspace(path: "/canonical/granted",
                                         identity: FileIdentity(device: 1, inode: 2)))],
            "the record names the identifier that was returned, and is born running")
        #expect(records.writes.first?.state == .queued,
                "durable before work begins, and saying the work has not begun")
    }

    @Test func `reports a persistence fault instead of acknowledging`() {
        let dispatcher = Dispatcher(configuration: Self.configuration,
                                    records: DispatchRecordsSpy(refuses: true),
                                    spawner: spawner, workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.fault(
            .persistence("\(DispatchRecordsSpy.Fault.cannotWrite)"))) {
            try dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }
        #expect(spawner.spawns.isEmpty, "nothing was started for a dispatch nobody could record")
    }

    @Test func `reports a spawn fault instead of acknowledging`() {
        let spawner = SpawnerSpy(refuses: true)
        let dispatcher = Dispatcher(configuration: Self.configuration, records: records,
                                    spawner: spawner, workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.fault(.spawn("\(SpawnerSpy.Fault.cannotStart)"))) {
            try dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }
        #expect(records.records.count == 1,
                "the record stands: it is what reconciliation settles against")
    }

    // MARK: Refusals, before any side effect

    @Test func `refuses an empty task`() {
        #expect(throws: Dispatcher.Failure.refused(.emptyTask)) {
            try dispatcher.dispatch(task: "", backend: "helper", workspace: .unconfined)
        }
        #expect(spawner.spawns.isEmpty)
    }

    @Test func `refuses an unknown backend and names the real options`() {
        #expect(throws: Dispatcher.Failure.refused(.noSuchBackend(named: "absent", configured: ["helper"]))) {
            try dispatcher.dispatch(task: "work", backend: "absent", workspace: .unconfined)
        }
        #expect(spawner.spawns.isEmpty)
    }

    @Test func `refuses a profile-masked backend`() {
        // ADR 012 clause 6: profile filtering binds dispatch, so a masked
        // backend cannot be reached by naming it directly. ADR 011 clause 10:
        // it is not offered as an alternative either, so the refusal lists
        // only what this project can actually see.
        let masked = Configuration(
            backends: ["helper": Self.helper, "hidden": Self.helper],
            profiles: [Profile(name: "safe", members: [.cli("helper")])],
            selection: .selecting(["safe"]))
        let dispatcher = Dispatcher(configuration: masked, records: records,
                                    spawner: spawner, workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.refused(
            .maskedBackend(named: "hidden", visible: ["helper"]))) {
            try dispatcher.dispatch(task: "work", backend: "hidden", workspace: .unconfined)
        }
        #expect(spawner.spawns.isEmpty)
    }

    @Test func `refuses a backend it cannot run without pretending it is absent`() {
        // The row is in the user's own configuration; answering "no such
        // backend" would have cowork denying something they can see. The
        // refusal names the reason instead.
        let declared = Configuration(
            backends: ["helper": Self.helper],
            unrunnableBackends: ["claude": "task_delivery = stdin_json_stream_user"])
        let dispatcher = Dispatcher(configuration: declared, records: records,
                                    spawner: spawner, workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.refused(.backendNotRunnable(
            named: "claude", because: "task_delivery = stdin_json_stream_user"))) {
            try dispatcher.dispatch(task: "work", backend: "claude", workspace: .unconfined)
        }
        #expect(spawner.spawns.isEmpty)
    }

    @Test func `a masked backend is not named among the real options`() {
        // Otherwise the refusal for a typo leaks the existence of backends this
        // project was deliberately not given.
        let masked = Configuration(
            backends: ["helper": Self.helper, "hidden": Self.helper],
            profiles: [Profile(name: "safe", members: [.cli("helper")])],
            selection: .selecting(["safe"]))
        let dispatcher = Dispatcher(configuration: masked, records: records,
                                    spawner: spawner, workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.refused(
            .noSuchBackend(named: "helpr", configured: ["helper"]))) {
            try dispatcher.dispatch(task: "work", backend: "helpr", workspace: .unconfined)
        }
    }

    @Test func `refuses interactive for a backend that cannot message`() { unimplemented() }

    @Test func `refuses standing instructions the backend cannot carry`() { unimplemented() }

    @Test func `refuses an occupied worktree location`() { unimplemented() }

    @Test(arguments: ["work\u{0}injected", "\u{0}", "trailing\u{0}"])
    func `refuses a NUL byte in the task`(task: String) {
        #expect(throws: Dispatcher.Failure.refused(.unrepresentableArgument)) {
            try dispatcher.dispatch(task: task, backend: "helper", workspace: .unconfined)
        }
        #expect(spawner.spawns.isEmpty)
    }

    @Test func `refuses a NUL byte in the backend name`() {
        #expect(throws: Dispatcher.Failure.refused(.unrepresentableArgument)) {
            try dispatcher.dispatch(task: "work", backend: "helper\u{0}", workspace: .unconfined)
        }
        #expect(spawner.spawns.isEmpty)
    }

    @Test func `a refusal leaves no record, no directory, no process`() {
        #expect(throws: Dispatcher.Failure.self) {
            try dispatcher.dispatch(task: "", backend: "helper", workspace: .unconfined)
        }
        #expect(throws: Dispatcher.Failure.self) {
            try dispatcher.dispatch(task: "work", backend: "absent", workspace: .unconfined)
        }
        #expect(throws: Dispatcher.Failure.self) {
            try dispatcherWithUnusableWorkspaces.dispatch(
                task: "work", backend: "helper", workspace: .granted(path: "/gone"))
        }

        #expect(records.records.isEmpty)
        #expect(spawner.spawns.isEmpty)
    }

    // MARK: The workspace grant

    @Test func `starts the worker in the workspace it was granted`() throws {
        let granted = ResolvedWorkspace(path: "/canonical/granted",
                                        identity: FileIdentity(device: 1, inode: 2))

        try dispatcher.dispatch(task: "work", backend: "helper",
                                workspace: .granted(path: "~/granted"))

        #expect(spawner.spawns.first?.workspace == granted,
                "the worker is given the resolved grant, not the path as typed")
    }

    @Test func `fails an unusable workspace before the task is disclosed`() {
        #expect(throws: Dispatcher.Failure.self) {
            try dispatcherWithUnusableWorkspaces.dispatch(
                task: "work", backend: "helper", workspace: .granted(path: "/gone"))
        }
        #expect(spawner.spawns.isEmpty, "nothing was told the task")
    }

    @Test func `records a null workspace as unconfined`() throws {
        try dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)

        #expect(spawner.spawns.first?.workspace == nil,
                "unconfined stays unconfined — no directory is silently substituted")
    }

    @Test func `reports the canonical workspace path, or null`() throws {
        try dispatcher.dispatch(task: "confined", backend: "helper",
                                workspace: .granted(path: "~/granted"))
        try dispatcher.dispatch(task: "unconfined", backend: "helper", workspace: .unconfined)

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
    func `passes the task as data, never as a command, flag, or extra argument`(task: String) throws {
        let id = try dispatcher.dispatch(task: task, backend: "helper", workspace: .unconfined)

        #expect(spawner.spawns == [SpawnerSpy.Run(
            invocation: Invocation.building(task, with: Self.helper), workspace: nil,
            bound: .default, mark: id)],
            "the command is untouched and the task arrives whole")
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"),
                "every payload names this path, so its existence means one was interpreted")
    }

    // MARK: What the child is born with

    @Test func `stops before task disclosure when a credential is missing`() { unimplemented() }

    // MARK: Standing instructions, worktrees

    @Test func `delivers standing instructions verbatim`() { unimplemented() }

    @Test func `provisions a fresh worktree before the worker starts`() { unimplemented() }

    @Test func `never gives one provisioned worktree to two dispatches`() { unimplemented() }

    // MARK: Transports, snapshot, station, lineage

    @Test func `relays an endpoint dispatch with no local agent process`() { unimplemented() }

    @Test func `serves every dispatch from the snapshot it was born with`() { unimplemented() }

    @Test func `keeps a dispatch alive after its caller exits`() { unimplemented() }

    @Test func `settles a record whose process never came to exist`() throws {
        // A record left running forever is the worst ending there is: nothing
        // will ever come back to finish it, and `status` would report a
        // dispatch in flight that never existed.
        let dispatcher = Dispatcher(configuration: Self.configuration, records: records,
                                    spawner: SpawnerSpy(refuses: true),
                                    workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.self) {
            try dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }

        let record = try #require(records.records.first)
        #expect(record.state == .failed, "the failure to start IS the ending")
        #expect(record.verdict?.diagnostics.contains("cli.did-not-start") == true)
    }

    // MARK: Running the work, and saying what it came to — S5

    @Test func `settles the record as succeeded when the worker exits zero`() throws {
        let id = try dispatcher.dispatch(task: "work", backend: "helper",
                                         workspace: .unconfined)

        let record = try #require(try records.record(id))
        #expect(record.state == .succeeded)
        #expect(record.verdict == Verdict(state: .succeeded, strength: .exitCodeOnly))
    }

    @Test(arguments: [1, 2, 42, 127])
    func `settles the record as failed and carries the status`(status: Int32) throws {
        let dispatcher = Dispatcher(
            configuration: Self.configuration, records: records,
            spawner: SpawnerSpy(produces: CompletedRun(exitStatus: status,
                                                       standardOutput: Transcript(text: ""))),
            workspaces: WorkspacesStub())

        let id = try dispatcher.dispatch(task: "work", backend: "helper",
                                         workspace: .unconfined)

        let record = try #require(try records.record(id))
        #expect(record.state == .failed)
        #expect(record.verdict?.diagnostics == ["cli.exit", "exit=\(status)"],
                "the measurement, in the caller's hands rather than diagnosed for them")
    }

    @Test func `a failing job is not a fault — the dispatch worked, the work did not`() throws {
        // The distinction the whole lifecycle rests on. Cowork did its job
        // perfectly; the worker did not do its own. Throwing here would report
        // cowork as broken every time a task legitimately fails.
        let dispatcher = Dispatcher(
            configuration: Self.configuration, records: records,
            spawner: SpawnerSpy(produces: CompletedRun(exitStatus: 1,
                                                       standardOutput: Transcript(text: ""))),
            workspaces: WorkspacesStub())

        let id = try dispatcher.dispatch(task: "work", backend: "helper",
                                         workspace: .unconfined)

        #expect(!id.value.isEmpty, "an identifier comes back exactly as it does on success")
    }

    @Test func `whenever an identifier comes back, its record has already ended`() throws {
        // The blocking contract, stated as the property it actually is. It is
        // narrower than "the record is always terminal": a store that cannot
        // write the ending leaves it running, and ADR 018 clause 5 is explicit
        // that a storage failure is not a committed ending. That case throws
        // rather than returning an identifier, which is what makes this true.
        let dispatcher = Dispatcher(
            configuration: Self.configuration, records: records,
            spawner: SpawnerSpy(produces: CompletedRun(exitStatus: 3,
                                                       standardOutput: Transcript(text: ""))),
            workspaces: WorkspacesStub())

        let id = try dispatcher.dispatch(task: "work", backend: "helper",
                                         workspace: .unconfined)

        #expect(try #require(try records.record(id)).state.isTerminal,
                "an identifier in a caller's hand never names a dispatch still in flight")
    }

    @Test func `reports a fault when the ending cannot be written down`() throws {
        // The run happened and cowork cannot say what it came to. That is
        // cowork failing at its own job, not the caller's request being wrong —
        // and no identifier comes back, because one would name a record that
        // still says running.
        let records = SettleRefusingRecords()
        let dispatcher = Dispatcher(configuration: Self.configuration, records: records,
                                    spawner: spawner, workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.fault(
            .persistence("\(SettleRefusingRecords.Fault.cannotWrite)"))) {
            try dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }
        #expect(records.records.first?.state == .running,
                "the ending was not committed, so the record honestly does not claim one")
    }

    @Test func `says so when the worker could not start AND the ending could not be recorded`() {
        // Found by review. Reporting only the spawn would leave the caller
        // unaware that `status` is about to keep claiming a worker that never
        // existed is still running — the more serious of the two problems,
        // and the one they cannot discover from the message.
        let records = SettleRefusingRecords()
        let dispatcher = Dispatcher(configuration: Self.configuration, records: records,
                                    spawner: SpawnerSpy(refuses: true),
                                    workspaces: WorkspacesStub())

        #expect(throws: Dispatcher.Failure.fault(.spawnAndCouldNotRecord(
            spawn: "\(SpawnerSpy.Fault.cannotStart)",
            persistence: "\(SettleRefusingRecords.Fault.cannotWrite)"))) {
            try dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }
        #expect(records.records.first?.state == .running,
                "and the record shows exactly the stranded state the message warns about")
    }

    @Test func `derives lineage and ignores forged attribution`() { unimplemented() }
}
