//: @use-case:dispatch.tool_servers.a_token_in_the_file_is_filled_at_dispatch
@testable import CoworkKit
import Foundation
import Testing

/// A token the owner wrote in the file is filled at dispatch, wherever it is.
///
/// One standard: the words a dispatch knows about itself — `{model}`,
/// `{effort}`, `{workspace}` — are filled into every owner-authored string that
/// reaches a worker, not only the argument lists that always took them. A
/// row's environment, a tool server's environment and arguments, and an inline
/// environment a dispatch supplies, all the same way.
@Suite
struct ATokenInTheFileIsFilledAtDispatchTests {
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let registry: Registry
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tokens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        registry = Registry(records: try FileSystemDispatchRecords(root: root),
                            owner: Epoch.minted(), outputRoot: root)
    }

    private static let row = Descriptor(
        executable: "/bin/sh", arguments: ["run", "{task}"], taskDelivery: .argv,
        environment: ["LANE": "{model} at {effort}", "HERE": "{workspace}", "BRIEF": "{task}"],
        modelArguments: ["--model", "{model}"], effortArguments: ["--effort", "{effort}"],
        mcpArguments: ["--mcp-config", "{mcp_config}"],
        mcpServerArguments: ["--allowed-tools", "mcp__{mcp_name}"])

    private static let ledger = ToolServer(
        command: "/bin/true", arguments: ["--author", "{model}"],
        environment: ["AUTHOR": "{model}", "MOOD": "fog"])

    private func spawned(backend: String, effort: String? = nil,
                         _ servers: [ToolServerRequest] = ["ledger"]) async throws
        -> (invocation: Invocation, file: String) {
        let configuration = Configuration(backends: ["helper": Self.row],
                                          toolServers: ["ledger": Self.ledger])
        let dispatcher = Dispatcher(configuration: configuration, registry: registry,
                                    control: control, events: { [events] in events },
                                    workspaces: WorkspacesStub())
        _ = try await dispatcher.dispatch(task: "work", backend: backend,
                                          workspace: .granted(path: root.path), interactive: false,
                                          effort: effort, toolServers: servers,
                                          intent: "a token test")
        let invocation = try #require(control.spawns.last).invocation
        let path = try #require(invocation.arguments.drop(while: { $0 != "--mcp-config" })
            .dropFirst().first)
        return (invocation, try String(contentsOfFile: path, encoding: .utf8))
    }

    // MARK: A row's own environment

    @Test func `a row's environment takes the model, the effort and the workspace`() async throws {
        let (invocation, _) = try await spawned(backend: "helper/opus-5", effort: "high")
        #expect(invocation.environment["LANE"] == "opus-5 at high")
        // The stub grants a canonical path of its own; what matters is that the
        // value is the workspace the worker was actually started in.
        #expect(invocation.environment["HERE"] == control.spawns.last?.workspace?.path,
                "\(String(describing: invocation.environment["HERE"]))")
    }

    @Test func `a bare dispatch fills {model} with the row's own name`() async throws {
        let (invocation, file) = try await spawned(backend: "helper")
        #expect(invocation.environment["LANE"]?.hasPrefix("helper at") == true)
        #expect(file.contains(#""AUTHOR":"helper""#), "\(file)")
    }

    @Test func `the task is never copied into an environment`() async throws {
        let (invocation, _) = try await spawned(backend: "helper/opus-5")
        #expect(invocation.environment["BRIEF"] == "{task}",
                "a brief leaked into a variable nothing redacts: \(invocation.environment)")
    }

    // MARK: A tool server's environment and arguments

    @Test func `a server's environment and arguments take the same tokens`() async throws {
        let (_, file) = try await spawned(backend: "helper/opus-5")
        #expect(file.contains(#""AUTHOR":"opus-5""#), "\(file)")
        #expect(file.contains(#"["--author","opus-5"]"#), "\(file)")
        #expect(file.contains(#""MOOD":"fog""#), "a value with no token changed: \(file)")
        #expect(!file.contains("{model}"), "\(file)")
    }

    @Test func `an inline environment is filled the same way`() async throws {
        let (_, file) = try await spawned(
            backend: "helper/opus-5",
            [ToolServerRequest(name: "ledger", environment: ["LANE": "lane-{model}"])])
        #expect(file.contains(#""LANE":"lane-opus-5""#), "\(file)")
    }

    // MARK: The standard itself

    @Test func `a token nothing is known for is left exactly as written`() {
        #expect(DispatchTokens.none.fill("{model} {effort} {workspace}") == "{model} {effort} {workspace}")
        #expect(DispatchTokens(model: "m").fill("{effort}") == "{effort}")
    }

    @Test func `a key is never filled`() {
        let filled = DispatchTokens(model: "m").fill(["{model}": "{model}"])
        #expect(filled == ["{model}": "m"])
    }

    @Test func `a server's command is never filled`() {
        let server = DispatchTokens(model: "m").fill(ToolServer(command: "/bin/{model}"))
        #expect(server.command == "/bin/{model}")
    }
}
//: @use-case:end dispatch.tool_servers.a_token_in_the_file_is_filled_at_dispatch
