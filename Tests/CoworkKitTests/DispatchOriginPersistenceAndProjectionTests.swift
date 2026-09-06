@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// Origin survives the process that observed it and reaches both existing
/// per-dispatch readers.
///
/// The durable spelling assumed by RED is one optional top-level `origin`
/// object in `record.json`, introduced at `versionThatCarriesOrigin`: 11, the
/// next version after `versionThatCarriesTags`. An origin-free record stays at
/// version 10 or older and reads with `origin == nil`; at version 11, a missing
/// `origin` object is damage rather than history. Neither case permits a reader
/// to reconstruct attribution from the machine doing the reading.
///
/// The outward text spelling is one `origin-*` line per scalar field. Kernel
/// start seconds and microseconds remain separate so the exact identity pair is
/// not rounded through a date. Optional launcher/tmux fields say `none observed`
/// on an observed origin, while a legacy record with no origin renders no
/// `origin-*` lines. Text fields use `-display` because process commands,
/// terminals, pane names, and Unix paths are bytes from outside the renderer.
@Suite
struct DispatchOriginPersistenceAndProjectionTests {
    private static let helper = Descriptor(executable: "/bin/cat", arguments: [],
                                           taskDelivery: .stdinRaw)

    private struct Harness {
        let root: URL
        let store: FileSystemDispatchRecords
        let registry: Registry
        let control: RecordingProcessControl
        let events: RecordingProcessEventSource
        let dispatcher: Dispatcher

        init(
            table: DispatchOriginProcessTable,
            environment: [String: String] = ["TMUX_PANE": "%71"],
            workingDirectory: String = "/work/durable"
        ) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("dispatch-origin-\(UUID().uuidString)")
            store = try FileSystemDispatchRecords(root: root)
            registry = Registry(records: store, owner: Epoch.minted())
            control = RecordingProcessControl()
            events = RecordingProcessEventSource()
            dispatcher = Dispatcher(
                configuration: Configuration(backends: [
                    "helper": DispatchOriginPersistenceAndProjectionTests.helper,
                ]),
                registry: registry,
                control: control,
                events: { [events] in events },
                workspaces: WorkspacesStub(),
                originProcessID: 1900,
                readOriginProcess: { [table] in table.read($0) },
                originEnvironment: environment,
                originWorkingDirectory: workingDirectory)
        }

        func remove() {
            do {
                try FileManager.default.removeItem(at: root)
            } catch {
                Issue.record("dispatch-origin fixture cleanup failed: \(error)")
            }
        }

        func recordFile(_ id: DispatchID) -> URL {
            root.appendingPathComponent(id.value).appendingPathComponent("record.json")
        }

        func storedJSON(_ id: DispatchID) throws -> [String: Any] {
            let data = try Data(contentsOf: recordFile(id))
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        func rewrite(_ id: DispatchID, _ stored: [String: Any]) throws {
            try JSONSerialization.data(withJSONObject: stored).write(to: recordFile(id))
        }
    }

    private static func fullTable(
        launcherCommand: String? = "zsh",
        terminal: String? = "ttys014"
    ) -> DispatchOriginProcessTable {
        DispatchOriginProcessTable([
            1900: .init(seconds: 81, microseconds: 93, parentProcessID: 1800,
                        command: "cowork", terminal: nil),
            1800: .init(seconds: 71, microseconds: 83, parentProcessID: 1700,
                        command: "wrapper", terminal: nil),
            1700: .init(seconds: 61, microseconds: 73, parentProcessID: 1,
                        command: launcherCommand, terminal: terminal),
        ])
    }

    @Test func `the origin version is exactly one after the tags version`() {
        #expect(DispatchRecord.versionThatCarriesOrigin
                == DispatchRecord.versionThatCarriesTags + 1)
    }

    @Test func `a complete origin survives a durable round trip exactly`() async throws {
        let harness = try Harness(table: Self.fullTable())
        defer { harness.remove() }

        let id = try await harness.dispatcher.dispatch(
            task: "persist the observation", backend: "helper", workspace: .unconfined)
        let written = try #require(try harness.store.record(id))
        let reader = try FileSystemDispatchRecords(openingExistingRoot: harness.root)
        let rebuilt = try #require(try reader.record(id))
        let stored = try harness.storedJSON(id)

        let writtenOrigin = try #require(written.origin)
        let rebuiltOrigin = try #require(rebuilt.origin)
        #expect(rebuiltOrigin == writtenOrigin,
                "a second process sees exactly what admission observed")
        let origin = rebuiltOrigin
        #expect(origin.processID == 1900)
        #expect(origin.startedAt == ProcessStartTime(seconds: 81, microseconds: 93))
        #expect(origin.launcherProcessID == 1700)
        #expect(origin.launcherCommand == "zsh")
        #expect(origin.terminal == "ttys014")
        #expect(origin.tmuxPane == "%71")
        #expect(origin.workingDirectory == "/work/durable")
        #expect(stored["version"] as? Int == DispatchRecord.versionThatCarriesOrigin,
                "the first origin-bearing writer moves the record version once")
        #expect(stored["origin"] is [String: Any],
                "origin is one optional durable fact, not reconstructed fields")
    }

    @Test func `an agent session survives process exit and reaches both renderers`() async throws {
        let harness = try Harness(
            table: Self.fullTable(),
            environment: [
                "TMUX_PANE": "%71",
                "SIDECAR_AGENT_CLIENT": "sidecar\\client",
                "SIDECAR_AGENT_SESSION_ID": "native\\session",
            ])
        defer { harness.remove() }

        let id = try await harness.dispatcher.dispatch(
            task: "persist the accepting agent session", backend: "helper", workspace: .unconfined)
        let reader = try FileSystemDispatchRecords(openingExistingRoot: harness.root)
        let rebuilt = try #require(try reader.record(id)?.origin)
        let agentSession = try #require(rebuilt.agentSession)
        #expect(agentSession.providerID == "sidecar\\client")
        #expect(agentSession.nativeSessionID == "native\\session")

        let stored = try harness.storedJSON(id)
        let origin = try #require(stored["origin"] as? [String: Any])
        let session = try #require(origin["agentSession"] as? [String: Any])
        #expect(session["providerID"] as? String == "sidecar\\client")
        #expect(session["nativeSessionID"] as? String == "native\\session")

        let status = try Status(records: harness.store).of(id).rendered
        let listed = try #require(Listing(records: harness.store).page(maxRows: 1).rows.first).rendered
        for (reader, rendered) in [("status", status), ("list", listed)] {
            #expect(rendered.contains("origin-agent-provider-display: sidecar\\\\client"),
                    "\(reader) did not render the hostile provider through HostileScalars")
            #expect(rendered.contains("origin-agent-session-display: native\\\\session"),
                    "\(reader) did not render the hostile session through HostileScalars")
        }
    }

    @Test func `missing optional origin subfields survive a durable round trip as missing`() async
        throws
    {
        let table = DispatchOriginProcessTable([
            1900: .init(seconds: 81, microseconds: 93, parentProcessID: 1800,
                        command: "cowork", terminal: nil),
            1800: .init(seconds: 71, microseconds: 83, parentProcessID: 1,
                        command: nil, terminal: "ttys020"),
            1: .init(seconds: 1, microseconds: 0, parentProcessID: 0,
                     command: nil, terminal: nil),
        ])
        let harness = try Harness(table: table, environment: [:])
        defer { harness.remove() }

        let id = try await harness.dispatcher.dispatch(
            task: "persist honest absences", backend: "helper", workspace: .unconfined)
        let before = try #require(try harness.store.record(id)?.origin)
        let reader = try FileSystemDispatchRecords(openingExistingRoot: harness.root)
        let after = try #require(try reader.record(id)?.origin)

        #expect(after == before)
        #expect(after.launcherProcessID == 1800)
        #expect(after.launcherCommand == nil)
        #expect(after.terminal == "ttys020")
        #expect(after.tmuxPane == nil)
    }

    @Test func `a version ten record without origin remains readable history`() throws {
        let harness = try Harness(table: Self.fullTable())
        defer { harness.remove() }
        let id = DispatchID()
        let legacy = DispatchRecord(
            id: id, backend: "helper", task: "written before origin", workspace: nil,
            configurationSnapshotRevision: "cw-snapshot-1-legacy",
            intent: "legacy work", tags: ["history"])

        try harness.store.write(legacy)
        let stored = try harness.storedJSON(id)
        let reader = try FileSystemDispatchRecords(openingExistingRoot: harness.root)
        let rebuilt = try #require(try reader.record(id))

        #expect(stored["version"] as? Int == DispatchRecord.versionThatCarriesTags)
        #expect(stored["origin"] == nil)
        #expect(rebuilt.origin == nil,
                "absence below the origin version is history, not damage or reconstruction")
        let status = try Status(records: harness.store).of(id).rendered
        #expect(!status.contains("\norigin-"))
        let listed = try #require(Listing(records: harness.store).page(maxRows: 1).rows.first)
        #expect(!listed.rendered.contains("\norigin-"))
    }

    @Test func `an origin version record with its required origin removed is damaged`() async
        throws
    {
        let harness = try Harness(table: Self.fullTable())
        defer { harness.remove() }
        let id = try await harness.dispatcher.dispatch(
            task: "detect a torn origin write", backend: "helper", workspace: .unconfined)
        var stored = try harness.storedJSON(id)
        stored["version"] = DispatchRecord.versionThatCarriesOrigin
        stored.removeValue(forKey: "origin")
        try harness.rewrite(id, stored)

        let reader = try FileSystemDispatchRecords(openingExistingRoot: harness.root)
        #expect(throws: DispatchRecordFault.self) {
            _ = try reader.record(id)
        }
    }

    @Test func `status and listing both carry and render every origin fact`() async throws {
        let harness = try Harness(table: Self.fullTable())
        defer { harness.remove() }
        let id = try await harness.dispatcher.dispatch(
            task: "project the observation", backend: "helper", workspace: .unconfined)
        let recorded = try #require(try harness.store.record(id))

        let status = try Status(records: harness.store).of(id)
        let row = try #require(Listing(records: harness.store).page(maxRows: 1).rows.first)
        let facts: DispatchRow.Facts
        switch row.kind {
        case let .dispatch(projected): facts = projected
        case let .damaged(code, detail):
            Issue.record("the origin-bearing record was listed as damaged: \(code), \(detail)")
            return
        }

        let recordedOrigin = try #require(recorded.origin)
        #expect(status.origin == recordedOrigin,
                "status carries the record fact rather than re-observing its reader")
        #expect(facts.origin == recordedOrigin,
                "listing carries the record fact rather than deriving it from a row name")
        let required = [
            "origin-process-id: 1900",
            "origin-started-at-seconds: 81",
            "origin-started-at-microseconds: 93",
            "origin-launcher-process-id: 1700",
            "origin-launcher-command-display:",
            "zsh",
            "origin-terminal-display:",
            "ttys014",
            "origin-tmux-pane-display:",
            "%71",
            "origin-working-directory-display:",
            "/work/durable",
            "origin-agent-provider-display: none observed",
            "origin-agent-session-display: none observed",
        ]
        for (reader, rendered) in [("status", status.rendered), ("listing", row.rendered)] {
            let missing = required.filter { !rendered.contains($0) }
            #expect(missing.isEmpty, "\(reader) omitted origin facts: \(missing)")
        }
    }

    @Test func `an observed origin renders missing launcher and tmux facts explicitly`() async
        throws
    {
        let table = DispatchOriginProcessTable([
            1900: .init(seconds: 81, microseconds: 93, parentProcessID: 1,
                        command: "cowork", terminal: nil),
            1: .init(seconds: 1, microseconds: 0, parentProcessID: 0,
                     command: "launchd", terminal: nil),
        ])
        let harness = try Harness(table: table, environment: [:])
        defer { harness.remove() }
        let id = try await harness.dispatcher.dispatch(
            task: "render honest absences", backend: "helper", workspace: .unconfined)

        let status = try Status(records: harness.store).of(id).rendered
        let list = try #require(Listing(records: harness.store).page(maxRows: 1).rows.first).rendered
        let required = [
            "origin-launcher-process-id: none observed",
            "origin-launcher-command-display: none observed",
            "origin-terminal-display: none observed",
            "origin-tmux-pane-display: none observed",
            "origin-agent-provider-display: none observed",
            "origin-agent-session-display: none observed",
        ]
        for (reader, rendered) in [("status", status), ("listing", list)] {
            let missing = required.filter { !rendered.contains($0) }
            #expect(missing.isEmpty, "\(reader) omitted explicit absence facts: \(missing)")
        }
    }

    struct HostileFieldCase: Sendable, CustomTestStringConvertible {
        let name: String
        let launcherCommand: String?
        let terminal: String?
        let environment: [String: String]
        let workingDirectory: String
        let escaped: String
        var testDescription: String { name }
    }

    private static let hostileFieldCases = [
        HostileFieldCase(
            name: "launcher command name", launcherCommand: "zsh\nverdict: forged",
            terminal: "ttys014", environment: ["TMUX_PANE": "%71"],
            workingDirectory: "/work/durable", escaped: #"zsh\u{A}verdict: forged"#),
        HostileFieldCase(
            name: "terminal name", launcherCommand: "zsh",
            terminal: "ttys014\nverdict: forged", environment: ["TMUX_PANE": "%71"],
            workingDirectory: "/work/durable", escaped: #"ttys014\u{A}verdict: forged"#),
        HostileFieldCase(
            name: "TMUX_PANE", launcherCommand: "zsh", terminal: "ttys014",
            environment: ["TMUX_PANE": "%71\nverdict: forged"],
            workingDirectory: "/work/durable", escaped: #"%71\u{A}verdict: forged"#),
        HostileFieldCase(
            name: "absolute working directory", launcherCommand: "zsh", terminal: "ttys014",
            environment: ["TMUX_PANE": "%71"],
            workingDirectory: "/work/durable\nverdict: forged",
            escaped: #"/work/durable\u{A}verdict: forged"#),
    ]

    @Test(arguments: hostileFieldCases)
    func `external origin text cannot forge a status or listing field`(_ sample: HostileFieldCase)
        async throws
    {
        let harness = try Harness(
            table: Self.fullTable(launcherCommand: sample.launcherCommand,
                                  terminal: sample.terminal),
            environment: sample.environment, workingDirectory: sample.workingDirectory)
        defer { harness.remove() }
        let id = try await harness.dispatcher.dispatch(
            task: "render hostile observation", backend: "helper", workspace: .unconfined)

        let status = try Status(records: harness.store).of(id).rendered
        let list = try #require(Listing(records: harness.store).page(maxRows: 1).rows.first).rendered
        for (reader, rendered) in [("status", status), ("listing", list)] {
            #expect(!rendered.split(separator: "\n").contains("verdict: forged")
                    && rendered.contains(sample.escaped),
                    "\(reader) did not preserve \(sample.name) visibly as escaped data")
        }
    }
}

/// The dispatch's OWN start reaches both readers, beside the origin's.
///
/// `origin-started-at-*` is when the session that asked was born, and a
/// session open since the morning dispatches all afternoon. A card that read
/// it as the dispatch's start counted a lane dispatched at 15:19 as two hours
/// and forty minutes old the moment it appeared (measured 2026-09-06). The
/// record has known the worker's own start since it began carrying the
/// worker; neither reader said it.
@Suite
struct WorkerStartProjectionTests {
    private static let helper = Descriptor(executable: "/bin/cat", arguments: [],
                                           taskDelivery: .stdinRaw)

    private func harness() throws -> (root: URL, store: FileSystemDispatchRecords,
                                      dispatcher: Dispatcher) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worker-start-\(UUID().uuidString)")
        let store = try FileSystemDispatchRecords(root: root)
        let registry = Registry(records: store, owner: Epoch.minted())
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": Self.helper]),
            registry: registry,
            control: RecordingProcessControl(),
            events: { RecordingProcessEventSource() },
            workspaces: WorkspacesStub())
        return (root, store, dispatcher)
    }

    @Test func `status and listing both state the worker's own start`() async throws {
        let (root, store, dispatcher) = try harness()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try await dispatcher.dispatch(
            task: "state when the worker began", backend: "helper", workspace: .unconfined)
        let started = ProcessStartTime(seconds: 1_788_704_376, microseconds: 59_093)
        try store.noteWorker(id, RecordedWorker(pid: 4242, started: started, group: 4242))

        let status = try Status(records: store).of(id).rendered
        let row = try #require(Listing(records: store).page(maxRows: 1).rows.first).rendered

        for (reader, rendered) in [("status", status), ("listing", row)] {
            #expect(rendered.contains("worker-started-at-seconds: 1788704376"),
                    "\(reader) does not say when the worker began")
            #expect(rendered.contains("worker-started-at-microseconds: 59093"),
                    "\(reader) drops the microseconds that make the pair an identity")
        }
    }

    @Test func `a record with no worker yet states no worker start`() async throws {
        let (root, store, dispatcher) = try harness()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try await dispatcher.dispatch(
            task: "nothing has been spawned", backend: "helper", workspace: .unconfined)

        let status = try Status(records: store).of(id).rendered
        let row = try #require(Listing(records: store).page(maxRows: 1).rows.first).rendered

        #expect(!status.contains("worker-started-at"))
        #expect(!row.contains("worker-started-at"))
    }

    @Test func `both schemas declare the worker start keys`() {
        for schema in [DispatchStatus.schema, DispatchRow.schema] {
            let keys = Set(schema.properties.map(\.key))
            #expect(keys.contains("worker-started-at-seconds"))
            #expect(keys.contains("worker-started-at-microseconds"))
        }
    }
}
