@testable import CoworkKit
import Foundation
import Testing

/// A detached worker receives its task however its row delivers one.
///
/// **Measured 2026-09-04, twice, on the owner's machine.** Two identical
/// dispatches to a claude row — `task_delivery = "stdin_json_stream_user"` —
/// one attached and one detached. The attached worker received its brief. The
/// detached worker's transcript was ten hook events and nothing else: no user
/// turn, no assistant turn, no result. It had read an EMPTY stdin, exited zero,
/// and cowork recorded it `succeeded`. With `workers.attachment = "detached"`
/// as the machine's standing answer, every claude dispatch from every session
/// was doing nothing and reporting success.
///
/// The cause was one comparison: the detached spawn wrote a task file only for
/// `stdin_raw`, the delivery codex uses, and gave every other stdin delivery
/// `/dev/null`. The bytes were never the problem — `Invocation.stdin` already
/// carries the right envelope for either — only whether a file was made for
/// them at all.
@Suite
struct ADetachedWorkerIsHandedItsTaskHoweverTheRowDeliversItTests {
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let records = DispatchRecordsSpy()
    private let registry: Registry
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("detach-delivery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        registry = Registry(records: records, owner: Epoch.minted(), outputRoot: root)
    }

    private func detached(_ delivery: Descriptor.TaskDelivery) async throws -> RecordingProcessControl.DetachedSpawn {
        let configuration = Configuration(
            general: GeneralSettings(workers: .detached),
            backends: ["helper": Descriptor(executable: "/bin/cat", arguments: [],
                                            taskDelivery: delivery)])
        let dispatcher = Dispatcher(configuration: configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())
        _ = try await dispatcher.dispatch(task: "THE BRIEF", backend: "helper",
                                          workspace: .unconfined, interactive: false,
                                          intent: "a delivery test", workers: .detached)
        return try #require(control.detachedSpawns.last)
    }

    // MARK: Every stdin delivery gets a file, and the file holds the brief

    @Test(arguments: [Descriptor.TaskDelivery.stdinRaw, .stdinJSONStreamUser])
    func `a stdin delivery reaches a detached worker as a file holding the brief`(
        delivery: Descriptor.TaskDelivery
    ) async throws {
        let spawn = try await detached(delivery)
        let input = try #require(spawn.sinks.input, """
            \(delivery.rawValue): no task file, so the worker's stdin is /dev/null and it \
            runs on an empty brief — reporting whatever it did as this task's answer
            """)
        let written = try String(contentsOf: input, encoding: .utf8)
        #expect(written.contains("THE BRIEF"), "\(delivery.rawValue): the file holds \(written)")
        // THE SAME BYTES an attached worker would have been piped. The envelope
        // is the delivery's business and the detached path must not re-encode
        // it: one spelling, made once, in `Invocation`.
        #expect(Data(written.utf8) == spawn.invocation.stdin)
    }

    @Test func `the json stream envelope is the user turn the worker expects`() async throws {
        let spawn = try await detached(.stdinJSONStreamUser)
        let written = try String(contentsOf: try #require(spawn.sinks.input), encoding: .utf8)
        #expect(written.contains(#""type":"user""#))
        #expect(written.contains(#""role":"user""#))
    }

    // MARK: And the one delivery that has no stdin gets none

    @Test func `an argv row is handed no task file, because its brief rode in argv`() async throws {
        let spawn = try await detached(.argv)
        #expect(spawn.sinks.input == nil)
        #expect(spawn.invocation.arguments.contains("THE BRIEF") || spawn.invocation.stdin == nil)
    }
}
