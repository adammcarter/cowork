@testable import CoworkKit
import Foundation
import Testing

/// Every worker is handed the server it speaks to its parent through, and
/// nobody has to write a line for it.
///
/// The owner's reading, 2026-09-04: a worker's voice — `tell_parent`,
/// `ask_parent`, `finish` — is cowork's to provide, not something a file opts
/// into. He had written `[mcp.worker]` into his own config by hand to get it,
/// which is exactly the line a second machine would forget. So the server is
/// built in: this binary in its `worker` mode, handed to every worker on every
/// row that can carry a server, under a name the file may not redefine.
@Suite
struct EveryWorkerIsHandedItsOwnVoiceTests {
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let registry: Registry
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("own-voice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // A REAL store, because the server file is claimed under the dispatch's
        // own records directory, and only a store that makes one has one.
        registry = Registry(records: try FileSystemDispatchRecords(root: root),
                            owner: Epoch.minted(), outputRoot: root)
    }

    /// A row shaped like the claude row: a config file plus a permit per server.
    private static let fileHarness = Descriptor(
        executable: "/bin/sh", arguments: ["run", "{task}"], taskDelivery: .argv,
        mcpArguments: ["--mcp-config", "{mcp_config}"],
        mcpServerArguments: ["--allowed-tools", "mcp__{mcp_name}"])

    /// A row that declares no way to carry a server at all.
    private static let deafHarness = Descriptor(
        executable: "/bin/sh", arguments: ["run", "{task}"], taskDelivery: .argv)

    private func dispatched(on row: Descriptor, naming servers: [ToolServerRequest] = [],
                            declaring: [String: ToolServer] = [:]) async throws -> Invocation {
        let configuration = Configuration(backends: ["helper": row], toolServers: declaring)
        let dispatcher = Dispatcher(configuration: configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())
        _ = try await dispatcher.dispatch(task: "work", backend: "helper", workspace: .unconfined,
                                          interactive: false, toolServers: servers,
                                          intent: "an own-voice test")
        return try #require(control.spawns.last).invocation
    }

    // MARK: Handed without asking

    @Test func `a dispatch that names no server still hands the worker its own voice`() async throws {
        let invocation = try await dispatched(on: Self.fileHarness)
        #expect(invocation.arguments.contains("mcp__worker"),
                "no permit for the worker server: \(invocation.arguments)")
        let file = try #require(invocation.arguments.drop(while: { $0 != "--mcp-config" }).dropFirst().first)
        let written = try String(contentsOfFile: file, encoding: .utf8)
        #expect(written.contains(#""worker""#), "the config file does not carry it: \(written)")
        // THIS BINARY, in its worker mode — not a path from anybody's file.
        #expect(written.contains(CoworkExecutable.path()))
        #expect(written.contains(#""worker"]"#) || written.contains(#"["worker"]"#))
    }

    @Test func `the owner's servers ride beside it, never instead of it`() async throws {
        let invocation = try await dispatched(
            on: Self.fileHarness, naming: ["oracle"],
            declaring: ["oracle": ToolServer(command: "/bin/true")])
        let permits = invocation.arguments.enumerated()
            .filter { $0.element == "--allowed-tools" }
            .map { invocation.arguments[$0.offset + 1] }
        #expect(permits == ["mcp__worker", "mcp__oracle"])
    }

    // MARK: A row that cannot carry a server is left exactly as it was

    @Test func `a row with no way to carry a server is handed nothing, and is not refused`() async throws {
        let invocation = try await dispatched(on: Self.deafHarness)
        #expect(!invocation.arguments.contains { $0.contains("worker") })
        #expect(invocation.arguments == ["run", "work"])
    }

    // MARK: The name is cowork's

    @Test func `a dispatch that names the built-in server is told it is already there`() async {
        await #expect(throws: Dispatcher.Failure.refused(.toolServerNamedTwice(named: "worker"))) {
            _ = try await dispatched(on: Self.fileHarness, naming: ["worker"])
        }
    }

    @Test func `a file that declares a server called worker is refused where it was written`() {
        #expect(throws: Configuration.Invalid.toolServerNameReserved(table: "mcp", name: "worker")) {
            try Configuration.read(source: """
                [cli.zen]
                executable = "/bin/sh"
                args = ["run", "{task}"]
                task_delivery = "argv"

                [mcp.worker]
                command = "/bin/sh"
                """)
        }
    }
}
