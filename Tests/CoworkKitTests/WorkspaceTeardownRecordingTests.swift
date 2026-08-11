@testable import CoworkKit
import Foundation
import Testing

/// What the record carries about teardown, and when it is written: the
/// declaration birth-frozen at admission, the spawn fact in the install
/// `spawned()` already performs, the two-stage fact through `noteTeardown` —
/// and all of it surviving the store across a restart (schema version 6),
/// because a policy inferred from configuration is a policy that changes
/// underneath a settled dispatch.
@Suite
struct WorkspaceTeardownRecordingTests {
    private static let deletionCanary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    private static let helper = Descriptor(executable: "/bin/cat", arguments: [],
                                           taskDelivery: .stdinRaw)
    private static let configuration = Configuration(backends: ["helper": helper])

    private let stage: URL

    init() throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("teardown-recording-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
    }

    private func store() throws -> FileSystemDispatchRecords {
        try FileSystemDispatchRecords(root: stage.appendingPathComponent("records",
                                                                         isDirectory: true))
    }

    private func declared(
        _ id: DispatchID = DispatchID(),
        endings: Set<DispatchState> = TeardownDeclaration.defaultEndings
    ) -> DispatchRecord {
        DispatchRecord(id: id, backend: "helper", task: "work",
                       workspace: ResolvedWorkspace(
                           path: "/tmp/never-resolved-\(id.value)",
                           identity: FileIdentity(device: 1, inode: 1)),
                       provisioned: true,
                       teardown: TeardownDeclaration(argv: ["/usr/bin/true", "{workspace}"],
                                                     endings: endings))
    }

    // MARK: Birth-frozen through the dispatcher

    @Test func `the declaration is frozen into the record at birth`() async throws {
        let rootURL = stage.appendingPathComponent("root", isDirectory: true)
        let root = try WorkspaceRoot(at: rootURL)
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let records = DispatchRecordsSpy()
        let registry = Registry(records: records, owner: Epoch.minted())
        let dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: FileSystemWorkspaces(), workspaceRoot: root)

        let id = try await dispatcher.dispatch(
            task: "work", backend: "helper", workspace: .provisioned,
            teardown: TeardownRequest(command: ["/usr/bin/true", "{workspace}"],
                                      on: ["succeeded", "failed"]))

        // Read what was FIRST written: the declaration is part of the birth
        // record, not something attached after a launch that may never happen.
        let born = try #require(records.writes.first { $0.id == id })
        #expect(born.provisioned, "a provisioned dispatch says so on its record")
        #expect(born.teardown == TeardownDeclaration(argv: ["/usr/bin/true", "{workspace}"],
                                                     endings: [.succeeded, .failed]),
                "the argv and the widened set are frozen at birth, verbatim")

        for identifier in control.spawnedIdentifiers { control.markExited(identifier, status: 0) }
        events.release()
        _ = await registry.wait(id, for: .seconds(5))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    @Test func `the default ending set is succeeded alone`() async throws {
        let rootURL = stage.appendingPathComponent("root", isDirectory: true)
        let root = try WorkspaceRoot(at: rootURL)
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let records = DispatchRecordsSpy()
        let registry = Registry(records: records, owner: Epoch.minted())
        let dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: FileSystemWorkspaces(), workspaceRoot: root)

        let id = try await dispatcher.dispatch(
            task: "work", backend: "helper", workspace: .provisioned,
            teardown: TeardownRequest(command: ["/usr/bin/true"]))

        let born = try #require(records.writes.first { $0.id == id })
        #expect(born.teardown?.endings == [.succeeded],
                "saying nothing about endings means the ADR 027 clause 4 default, recorded")

        for identifier in control.spawnedIdentifiers { control.markExited(identifier, status: 0) }
        events.release()
        _ = await registry.wait(id, for: .seconds(5))
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: Version 6 through the filesystem store

    @Test func `the declaration round-trips the store across a restart`() throws {
        let record = declared(endings: [.succeeded, .failed, .cancelled])
        _ = try store().write(record)

        // A NEW store over the same root is the restart: nothing but the
        // bytes crosses it, so what comes back is what version 6 keeps —
        // never what this process happens to remember, and never today's
        // configuration.
        let reopened = try #require(try store().record(record.id))
        #expect(reopened.provisioned, "provisioned survives the crossing")
        #expect(reopened.teardown == record.teardown,
                "the argv and the widened set are read back off the bytes")
    }

    @Test func `the spawn is recorded in the install spawned already performs`() throws {
        let record = declared()
        let writing = try store()
        _ = try writing.write(record)
        _ = try writing.launching(record.id, owner: nil)
        _ = try writing.spawned(record.id, owner: nil)

        // Zero extra IO: `spawned` already installs `launching -> running`,
        // and the fact rides that install (risk R3).
        let reopened = try #require(try store().record(record.id))
        #expect(reopened.everSpawned, """
                the registered spawn is durable, so a later startup can tell a stranded \
                never-spawned directory from one whose worker ran
                """)
        #expect(reopened.state == .running)
    }

    @Test func `a never-spawned record stays provably never-spawned`() throws {
        // The other half of the same fact, and the half the startup pass acts
        // on: a record that never registered a spawn must never read as one
        // that did.
        let record = declared()
        let writing = try store()
        _ = try writing.write(record)
        _ = try writing.launching(record.id, owner: nil)

        let reopened = try #require(try store().record(record.id))
        #expect(!reopened.everSpawned)
        #expect(reopened.state == .launching)
    }

    @Test func `noteTeardown writes the fact and touches nothing else`() throws {
        let record = declared()
        let writing = try store()
        _ = try writing.write(record)
        _ = try writing.start(record.id)
        _ = try writing.settle(record.id,
                               as: Verdict(state: .succeeded, strength: .exitCodeOnly),
                               with: RetainedOutput(standardOutput: Transcript(text: "done")))
        let before = try #require(try writing.record(record.id))

        let fact = TeardownFact(
            hook: TeardownFact.Hook(exit: 3, deadlineExpired: false,
                                    diagnostics: "left a lock behind"),
            reclaim: .removed)
        _ = try writing.noteTeardown(record.id, fact, owner: nil)

        let after = try #require(try store().record(record.id))
        #expect(after.teardownFact == fact, "the two-stage fact is durable")
        // Structurally untouched: the fact explains what happened AFTER the
        // ending, and may never delay, erase or rewrite any of it — a hook
        // exiting 3 on a succeeded dispatch leaves it succeeded (ADR 027
        // clause 8).
        #expect(after.state == before.state)
        #expect(after.verdict == before.verdict)
        #expect(after.containment == before.containment)
        #expect(after.sawEOF == before.sawEOF)
        #expect(after.settlement == before.settlement)
        #expect(after.output == before.output)
        #expect(after.teardown == before.teardown)
    }

    // MARK: Stored bytes reach the runner, and the runner distrusts them

    @Test func `a stored command with no elements reaches the runner as a refusal`()
        async throws {
        // The whole path, bytes included: what the store rebuilds is what the
        // runner is handed, so an empty argv on disk must arrive as something
        // the runner can refuse rather than as a declaration it indexes into.
        let record = declared()
        let writing = try store()
        _ = try writing.write(record)

        let file = writing.recordFile(of: record.id)
        var stored = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        stored["teardownArgv"] = [String]()
        try JSONSerialization.data(withJSONObject: stored).write(to: file)

        let reopened = try #require(try store().record(record.id))
        #expect(reopened.teardown?.argv.isEmpty == true,
                "the bytes are read back as they are, never repaired into a command")

        let root = try WorkspaceRoot(at: stage.appendingPathComponent("root", isDirectory: true))
        let fact = await TeardownRunner(control: RealProcessControl(), root: root)
            .tearDown(reopened)
        #expect(fact.hook?.fault == .notStarted, """
            and the runner judges the stored declaration before it indexes into it — \
            `argv[0]` on these bytes is a process-wide trap at settle time, which would \
            take every other live dispatch with it
            """)
        #expect(fact.reclaim == nil, """
            the refusal holds the directory rather than reclaiming it: this record's \
            workspace does not exist, and a reclaim that ran would have said `already_absent`
            """)
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: History (arrival-green guard)

    @Test func `a record from before teardown existed reads as undeclared`() throws {
        // GUARD — green from the skeleton onward, and it must stay green when
        // the store moves to version 6: absence of the fields is HISTORY, and
        // history decodes to the defaults — undeclared, never spawned nowhere
        // provable, no fact — never to a decode refusal and never to an
        // invented declaration.
        let record = DispatchRecord(id: DispatchID(), backend: "helper", task: "work",
                                    workspace: nil)
        let writing = try store()
        _ = try writing.write(record)

        // Age the bytes to the grammar before this slice: drop every
        // teardown-family key however it ends up being spelt, and stamp the
        // version the pre-slice writer stamped.
        let file = writing.recordFile(of: record.id)
        var stored = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        stored = stored.filter { key, _ in
            !key.hasPrefix("teardown") && !key.hasPrefix("everSpawned")
                && !key.hasPrefix("provisioned")
        }
        stored["version"] = 5
        try JSONSerialization.data(withJSONObject: stored).write(to: file)

        let reopened = try #require(try store().record(record.id))
        #expect(!reopened.provisioned)
        #expect(reopened.teardown == nil)
        #expect(!reopened.everSpawned)
        #expect(reopened.teardownFact == nil)
    }
}
