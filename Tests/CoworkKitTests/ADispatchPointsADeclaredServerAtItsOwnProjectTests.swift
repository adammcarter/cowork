//: @use-case:dispatch.tool_servers.a_dispatch_points_a_declared_server_at_its_own_project
@testable import CoworkKit
import Foundation
import Testing

/// One declaration, many projects.
///
/// ```
///   [mcp.oracle]                          the owner's file, once
///   command = "/opt/homebrew/bin/oracle"
///     [mcp.oracle.env]
///     ORACLE_ROOT_DIR   = "/repos/cowork"
///     ORACLE_TRUST_MODE = "unsigned-dev"
///
///   tool_servers: ["oracle"]              exactly as declared
///   tool_servers: [{"name": "oracle",     the same server, this project
///                   "env": {"ORACLE_ROOT_DIR": "/repos/other",
///                           "ORACLE_AGENT":    "lane-inline"}}]
/// ```
///
/// **The rule does not move.** An object may carry a `name` and an `env` and
/// NOTHING else: `command` and `args` are refused BY NAME, because a dispatch
/// that could set them could make cowork run anything as the user (ADR 002,
/// ADR 006 clause 1, ADR 007 clause 5). Every environment entry a dispatch
/// supplies goes through the SAME locks a `[mcp.*.env]` entry goes through at
/// load — the protected set, and a credential-shaped name — through the same
/// function, not a second copy of the rule.
@Suite
struct ADispatchPointsADeclaredServerAtItsOwnProjectTests {
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let registry: Registry
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("inline-env-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        registry = Registry(records: try FileSystemDispatchRecords(root: root),
                            owner: Epoch.minted(), outputRoot: root)
    }

    /// A row shaped like the claude row: a config file plus a permit per server.
    private static let fileHarness = Descriptor(
        executable: "/bin/sh", arguments: ["run", "{task}"], taskDelivery: .argv,
        mcpArguments: ["--mcp-config", "{mcp_config}"],
        mcpServerArguments: ["--allowed-tools", "mcp__{mcp_name}"])

    /// A row that can load a server and has no way to deliver an environment.
    private static let environmentlessHarness = Descriptor(
        executable: "/bin/sh", arguments: ["run", "{task}"], taskDelivery: .argv,
        mcpServerArguments: ["-c", "mcp_servers.{mcp_name}.command={mcp_command}"])

    private static let oracle = ToolServer(
        command: "/bin/true",
        environment: ["ORACLE_ROOT_DIR": "/repos/cowork",
                      "ORACLE_TRUST_MODE": "unsigned-dev"])

    private func dispatching(
        on row: Descriptor = fileHarness,
        naming servers: [ToolServerRequest],
        declaring: [String: ToolServer] = ["oracle": oracle]
    ) -> Dispatcher {
        Dispatcher(configuration: Configuration(backends: ["helper": row],
                                                toolServers: declaring),
                   registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub())
    }

    private func dispatched(on row: Descriptor = fileHarness,
                            naming servers: [ToolServerRequest],
                            declaring: [String: ToolServer] = ["oracle": oracle]
    ) async throws -> Invocation {
        _ = try await dispatching(on: row, naming: servers, declaring: declaring)
            .dispatch(task: "work", backend: "helper", workspace: .unconfined,
                      interactive: false, toolServers: servers,
                      intent: "an inline environment test")
        return try #require(control.spawns.last).invocation
    }

    /// The environment the worker's own config file says this server gets.
    private func servedEnvironment(_ invocation: Invocation,
                                   for server: String) throws -> [String: String] {
        let path = try #require(invocation.arguments
            .drop(while: { $0 != "--mcp-config" }).dropFirst().first)
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
        let document = try #require(try JSONSerialization
            .jsonObject(with: bytes) as? [String: Any])
        let servers = try #require(document["mcpServers"] as? [String: Any])
        let entry = try #require(servers[server] as? [String: Any])
        return try #require(entry["env"] as? [String: String])
    }

    // MARK: The merge

    @Test func `a dispatch's own value wins, the declaration's other keys survive, and a new key is added`() async throws {
        let invocation = try await dispatched(naming: [
            ToolServerRequest(name: "oracle",
                              environment: ["ORACLE_ROOT_DIR": "/repos/other",
                                            "ORACLE_AGENT": "lane-inline"]),
        ])

        #expect(try servedEnvironment(invocation, for: "oracle") == [
            // the dispatch's, over the declaration's
            "ORACLE_ROOT_DIR": "/repos/other",
            // the declaration's own, untouched
            "ORACLE_TRUST_MODE": "unsigned-dev",
            // the dispatch's own, added
            "ORACLE_AGENT": "lane-inline",
        ])
    }

    @Test func `a bare name is exactly what it was, and both forms may appear in one list`() async throws {
        let invocation = try await dispatched(
            naming: ["oracle", ToolServerRequest(name: "xcode",
                                                 environment: ["XCODE_LANE": "inline"])],
            declaring: ["oracle": Self.oracle, "xcode": ToolServer(command: "/bin/true")])

        #expect(try servedEnvironment(invocation, for: "oracle") == [
            "ORACLE_ROOT_DIR": "/repos/cowork", "ORACLE_TRUST_MODE": "unsigned-dev",
        ])
        #expect(try servedEnvironment(invocation, for: "xcode") == ["XCODE_LANE": "inline"])
    }

    /// The declaration is not edited. A second dispatch names the same server
    /// bare and gets the owner's own file, not the last caller's project.
    @Test func `an override lasts one dispatch and never touches the declaration`() async throws {
        let dispatcher = dispatching(naming: [])
        for servers in [[ToolServerRequest(name: "oracle",
                                           environment: ["ORACLE_ROOT_DIR": "/repos/other"])],
                        ["oracle"]] {
            _ = try await dispatcher.dispatch(task: "work", backend: "helper",
                                              workspace: .unconfined, interactive: false,
                                              toolServers: servers, intent: "twice")
        }
        let second = try #require(control.spawns.last).invocation
        #expect(try servedEnvironment(second, for: "oracle")["ORACLE_ROOT_DIR"]
            == "/repos/cowork")
    }

    // MARK: The locks, unmoved

    @Test(arguments: ["PATH", "HOME", "DYLD_INSERT_LIBRARIES", "BASH_ENV", "COWORK_DISPATCH_ID"])
    func aProtectedKeyIsRefusedByName(_ key: String) async throws {
        await #expect(throws: Dispatcher.Failure.refused(
            .toolServerEnvironmentProtected(named: "oracle", key: key))) {
            _ = try await dispatched(naming: [
                ToolServerRequest(name: "oracle", environment: [key: "/anything"]),
            ])
        }
    }

    @Test func `a credential-shaped key is refused, so a secret never rides in a tool argument`() async throws {
        await #expect(throws: (any Error).self) {
            _ = try await dispatched(naming: [
                ToolServerRequest(name: "oracle",
                                  environment: ["ORACLE_API_KEY": "sk-not-a-real-secret"]),
            ])
        }
    }

    @Test func `an unknown name is refused exactly as the string form is`() async throws {
        await #expect(throws: Dispatcher.Failure.refused(
            .toolServerUnknown(named: "ghost", declared: ["oracle"]))) {
            _ = try await dispatched(naming: [ToolServerRequest(name: "ghost")])
        }
    }

    @Test func `an object naming the built-in worker server is refused as the string form is`() async throws {
        await #expect(throws: Dispatcher.Failure.refused(
            .toolServerNamedTwice(named: "worker"))) {
            _ = try await dispatched(naming: [
                ToolServerRequest(name: "worker", environment: ["A": "b"]),
            ])
        }
    }

    @Test func `one server named twice, once each way, is refused`() async throws {
        await #expect(throws: Dispatcher.Failure.refused(
            .toolServerNamedTwice(named: "oracle"))) {
            _ = try await dispatched(naming: [
                "oracle", ToolServerRequest(name: "oracle", environment: ["A": "b"]),
            ])
        }
    }

    @Test(arguments: ["", " ", "or acle", "or.acle", "or/acle"])
    func aNameThatCannotBeOneServerIsRefused(_ name: String) async throws {
        await #expect(throws: (any Error).self) {
            _ = try await dispatched(naming: [ToolServerRequest(name: name)])
        }
    }

    /// THE MERGED environment is what the row must be able to carry. A
    /// declaration with no environment at all plus an inline one is still an
    /// environment, and a row with nowhere to put it is refused rather than
    /// silently serving the server without the values the caller chose.
    @Test func `a row that cannot carry an environment refuses an inline one`() async throws {
        await #expect(throws: Dispatcher.Failure.refused(
            .toolServerEnvironmentNotCarried(named: "plain", row: "helper"))) {
            _ = try await dispatched(
                on: Self.environmentlessHarness,
                naming: [ToolServerRequest(name: "plain", environment: ["A": "b"])],
                declaring: ["plain": ToolServer(command: "/bin/true")])
        }
    }

    // MARK: What the record stores, and what a resume therefore inherits

    /// NAMES and OVERRIDES, and nothing of the owner's. The command is not
    /// there, and neither are the declaration's own values — a record carrying
    /// either would be a second place a server is defined, ageing where nobody
    /// can see it. What it does carry is what the CALLER asked for, which is
    /// what a resume has to be able to inherit.
    @Test func `the record keeps the names and the caller's overrides, and no definition`()
    async throws {
        let store = try FileSystemDispatchRecords(root: root)
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: ["helper": Self.fileHarness],
                                         toolServers: ["oracle": Self.oracle,
                                                       "xcode": ToolServer(command: "/bin/true")]),
            registry: Registry(records: store, owner: Epoch.minted(), outputRoot: root),
            control: control, events: { [events] in events }, workspaces: WorkspacesStub())
        let id = try await dispatcher.dispatch(
            task: "work", backend: "helper", workspace: .unconfined, interactive: false,
            toolServers: ["oracle", ToolServerRequest(name: "xcode",
                                                      environment: ["XCODE_LANE": "inline"])],
            intent: "a record test")

        // Read back off the disk, not out of memory: the question is what a
        // later process holding nothing but `record.json` can say.
        let read = try #require(try store.record(id))
        #expect(read.toolServers == ["oracle",
                                     ToolServerRequest(name: "xcode",
                                                       environment: ["XCODE_LANE": "inline"])])
        let bytes = try String(contentsOf: store.recordFile(of: id), encoding: .utf8)
        #expect(!bytes.contains("/bin/true"), "the record carries a command: \(bytes)")
        #expect(!bytes.contains("ORACLE_TRUST_MODE"),
                "the record froze a copy of the owner's own declaration: \(bytes)")
    }

    // MARK: Bounded, because it is worker-supplied text in a durable record

    @Test func `an environment with more entries than the bound is refused`() async throws {
        let many = Dictionary(uniqueKeysWithValues:
            (0...ToolServerRequest.maximumEnvironmentEntries).map { ("K\($0)", "v") })
        await #expect(throws: (any Error).self) {
            _ = try await dispatched(naming: [
                ToolServerRequest(name: "oracle", environment: many),
            ])
        }
    }

    @Test func `an oversized value is refused`() async throws {
        let long = String(repeating: "x",
                          count: ToolServerRequest.maximumEnvironmentValueBytes + 1)
        await #expect(throws: (any Error).self) {
            _ = try await dispatched(naming: [
                ToolServerRequest(name: "oracle", environment: ["ORACLE_ROOT_DIR": long]),
            ])
        }
    }
}
//: @use-case:end dispatch.tool_servers.a_dispatch_points_a_declared_server_at_its_own_project
