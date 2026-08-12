@testable import CoworkKit
import Foundation
import Testing

struct LineageDerivationCase: Sendable, CustomTestStringConvertible {
    let name: String
    let host: [String: String]
    let expectedParent: String?
    let expectedRoot: String?

    var testDescription: String { name }
}

private let lineageDerivationCases = [
    LineageDerivationCase(name: "both absent", host: [:],
                          expectedParent: nil, expectedRoot: nil),
    LineageDerivationCase(name: "only root",
                          host: ["COWORK_ROOT_ID": "s_root"],
                          expectedParent: "s_root", expectedRoot: "s_root"),
    LineageDerivationCase(name: "only dispatch",
                          host: ["COWORK_DISPATCH_ID": "d_parent"],
                          expectedParent: "d_parent", expectedRoot: nil),
    LineageDerivationCase(name: "both present",
                          host: ["COWORK_DISPATCH_ID": "d_parent",
                                 "COWORK_ROOT_ID": "s_root"],
                          expectedParent: "d_parent", expectedRoot: "s_root"),
    LineageDerivationCase(name: "empty root with a dispatch",
                          host: ["COWORK_DISPATCH_ID": "d_parent", "COWORK_ROOT_ID": ""],
                          expectedParent: "d_parent", expectedRoot: nil),
    LineageDerivationCase(name: "empty dispatch with a root",
                          host: ["COWORK_DISPATCH_ID": "", "COWORK_ROOT_ID": "s_root"],
                          expectedParent: "s_root", expectedRoot: "s_root"),
    LineageDerivationCase(name: "both present but empty",
                          host: ["COWORK_DISPATCH_ID": "", "COWORK_ROOT_ID": ""],
                          expectedParent: nil, expectedRoot: nil),
]

/// ADR 015's attribution rules at the layer that owns each one: pure
/// derivation, dispatcher admission, record lifecycle, durable storage, and
/// cancellation. A value beside the layer that decides it is only a proxy and
/// would let the actual rule move unnoticed.
@Suite
struct LineageTests {
    private static let helper = Descriptor(executable: "/bin/cat", arguments: [],
                                           taskDelivery: .stdinRaw)
    private static let configuration = Configuration(backends: ["helper": helper])

    @Test(arguments: lineageDerivationCases)
    func `derives parent and root only from non-empty host marks`(
        example: LineageDerivationCase
    ) {
        // DRIVER — Lineage.derived. Absent and empty are deliberately the same
        // input claim; a freshly minted fallback is deliberately not a shared
        // `s_unknown` bucket.
        let lineage = Lineage.derived(from: example.host)

        if let expectedRoot = example.expectedRoot {
            #expect(lineage.root == expectedRoot,
                    "the non-empty host root is inherited verbatim")
        } else {
            #expect(lineage.root.hasPrefix("s_") && lineage.root.count > 2,
                    "an absent or empty root mints a non-empty server root: \(lineage.root)")
        }
        if let expectedParent = example.expectedParent {
            #expect(lineage.parent == expectedParent,
                    "the immediate parent comes from the non-empty dispatch mark")
        } else {
            #expect(lineage.parent == lineage.root,
                    "with no non-empty dispatch mark, the server root is its own parent")
        }
    }

    @Test func `mints a unique root for every server instance that can derive none`() {
        // DRIVER — minting. Many matters here: one successful value cannot
        // distinguish a UUID mint from a constant whose spelling merely looks
        // plausible.
        let many = (0..<64).map { _ in Lineage.derived(from: [:]) }
        let roots = many.map(\.root)

        #expect(Set(roots).count == roots.count,
                "64 unrelated unknown sessions were grouped under \(Set(roots).count) roots")
        #expect(roots.allSatisfy { $0.hasPrefix("s_") && $0.count > 2 },
                "every minted root is a non-empty server identifier: \(roots)")
        #expect(!roots.contains("s_unknown"), "unknown is never one shared attribution bucket")
        #expect(many.allSatisfy { $0.parent == $0.root },
                "a host session with no dispatch mark is its own root parent")
    }

    @Test func `a nested chain keeps the original root`() {
        // DRIVER — Lineage.derived. This is ADR 015's confirmation sentence:
        // each child moves the immediate parent and never starts a new tree.
        let depthOne = Lineage.derived(from: [
            "COWORK_DISPATCH_ID": "d_one", "COWORK_ROOT_ID": "s_original",
        ])
        let depthTwo = Lineage.derived(from: [
            "COWORK_DISPATCH_ID": "d_two", "COWORK_ROOT_ID": depthOne.root,
        ])

        #expect(depthOne == Lineage(parent: "d_one", root: "s_original"),
                "the first nested server names its caller and the original root")
        #expect(depthTwo == Lineage(parent: "d_two", root: "s_original"),
                "depth changes the parent only; it never replaces the root")
    }

    @Test func `one dispatcher reuses one server lineage for every dispatch`() async throws {
        // DRIVER — Dispatcher admission. The root is per accepting server,
        // never re-minted at each of its record sites.
        let expected = Lineage(parent: "s_station", root: "s_station")
        let records = DispatchRecordsSpy()
        let registry = Registry(records: records, owner: Epoch.minted())
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub(), lineage: expected)

        let first = try await dispatcher.dispatch(task: "one", backend: "helper",
                                                  workspace: .unconfined)
        let second = try await dispatcher.dispatch(task: "two", backend: "helper",
                                                   workspace: .unconfined)

        #expect(records.writes.map(\.lineage) == [expected, expected],
                "both records inherit the one lineage the dispatcher was born with")
        for identifier in control.spawnedIdentifiers { control.markExited(identifier, status: 0) }
        events.release()
        _ = await registry.wait(first, for: .seconds(120))
        _ = await registry.wait(second, for: .seconds(120))
    }

    @Test func `lineage is frozen at birth through the whole dispatch lifecycle`() async throws {
        // DRIVER — the record's real lifecycle, not its constructor. A field
        // attached after admission can pass a constructor test while leaving a
        // write-ahead reader with no lineage during the launch window.
        let expected = Lineage(parent: "d_parent", root: "s_root")
        let records = DispatchRecordsSpy()
        let registry = Registry(records: records, owner: Epoch.minted())
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let dispatcher = Dispatcher(configuration: Self.configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub(), lineage: expected)

        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)
        let writeAhead = records.writes.first?.lineage
        control.markExited(control.lastSpawned, status: 0)
        events.release()
        // This asserts arrival, not speed.
        let ending = await registry.wait(id, for: .seconds(120))

        #expect(writeAhead == expected,
                "the durable record carries lineage before the worker starts")
        #expect(ending?.lineage == writeAhead && ending?.lineage == expected,
                "every later state carries the exact birth value unchanged")
    }

    @Test func `forging lineage changes nothing about cancellation`() async throws {
        // GUARD — Registry.cancel (ADR 015 clause 10). This is green before
        // lineage lands because cancellation already reads no attribution. Its
        // mutation proof plants the forbidden gate in Registry.cancel itself.
        let records = DispatchRecordsSpy()
        let registry = Registry(records: records, owner: Epoch.minted())
        let ownControl = RecordingProcessControl()
        let ownEvents = RecordingProcessEventSource()
        let foreignControl = RecordingProcessControl()
        let foreignEvents = RecordingProcessEventSource()
        let own = Dispatcher(configuration: Self.configuration, registry: registry,
                             control: ownControl, events: { [ownEvents] in ownEvents },
                             workspaces: WorkspacesStub(),
                             lineage: Lineage(parent: "s_station", root: "s_station"))
        let foreign = Dispatcher(configuration: Self.configuration, registry: registry,
                                 control: foreignControl,
                                 events: { [foreignEvents] in foreignEvents },
                                 workspaces: WorkspacesStub(),
                                 lineage: Lineage(parent: "d_forged", root: "s_foreign"))

        let ours = try await own.dispatch(task: "ours", backend: "helper",
                                          workspace: .unconfined)
        let forged = try await foreign.dispatch(task: "foreign", backend: "helper",
                                                workspace: .unconfined)
        let ownOutcome = await registry.cancel(ours)
        let forgedOutcome = await registry.cancel(forged)

        guard case .won = ownOutcome else {
            Issue.record("ordinary cancellation did not win: \(ownOutcome)")
            return
        }
        #expect(forgedOutcome == ownOutcome,
                "a wholly foreign root changed cancellation: \(forgedOutcome)")
    }

    @Test func `an endpoint dispatch inherits the accepting server lineage and spawns nothing`() async throws {
        // DRIVER — Dispatcher's endpoint record site. Port 1 is intentionally
        // unavailable; admission and the write-ahead record precede the relay's
        // eventual network ending, and no local spawn exists on either path.
        let expected = Lineage(parent: "d_acceptor", root: "s_acceptor")
        let records = DispatchRecordsSpy()
        let registry = Registry(records: records, owner: Epoch.minted())
        let control = RecordingProcessControl()
        let configuration = Configuration(
            backends: ["helper": Self.helper],
            providers: ["relay": Provider(baseURL: "http://127.0.0.1:1")])
        let dispatcher = Dispatcher(configuration: configuration, registry: registry,
                                    control: control, workspaces: WorkspacesStub(),
                                    lineage: expected)

        let id = try await dispatcher.dispatch(task: "endpoint work", backend: "relay/model",
                                               workspace: .unconfined)

        #expect(records.writes.first(where: { $0.id == id })?.lineage == expected,
                "the endpoint write-ahead record lost the accepting server's lineage")
        #expect(control.spawns.isEmpty,
                "an endpoint lineage must never be carried by a local environment")
        await registry.shutdown()
    }

    @Test func `lineage survives the durable store across a restart`() throws {
        // DRIVER — FileSystemDispatchRecords encode/decode. An in-memory record
        // proves nothing about the bytes a later cowork process will read.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lineage-records-\(UUID().uuidString)")
        let lineage = Lineage(parent: "d_parent", root: "s_root")
        let id = DispatchID()
        let writer = try FileSystemDispatchRecords(root: root)
        _ = try writer.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                            workspace: nil, lineage: lineage))

        let reader = try FileSystemDispatchRecords(root: root)
        let reopened = try #require(try reader.record(id),
                                    "the second store could not read the durable record")
        #expect(reopened.lineage == lineage,
                "the second store rebuilt no lineage from the durable record")
    }

    @Test func `a record from before lineage existed stays unattributed`() throws {
        // GUARD — FileSystemDispatchRecords decode. Absence is HISTORY: never a
        // shared `s_unknown`, never a fresh root, and never a guessed parent.
        // Its mutation proof plants that guess in Stored.record(), the decoder
        // where the forbidden reconstruction would otherwise live.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pre-lineage-records-\(UUID().uuidString)")
        let writer = try FileSystemDispatchRecords(root: root)
        let id = DispatchID()
        _ = try writer.write(DispatchRecord(id: id, backend: "helper", task: "old work",
                                            workspace: nil))
        let file = writer.recordFile(of: id)
        var stored = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        stored["version"] = 6
        stored["parent"] = nil
        stored["root"] = nil
        try JSONSerialization.data(withJSONObject: stored).write(to: file)

        let reopened = try #require(try FileSystemDispatchRecords(root: root).record(id))
        #expect(reopened.lineage == nil,
                "history was assigned lineage nobody recorded: \(String(describing: reopened.lineage))")
    }
}
