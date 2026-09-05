//: @use-case:dispatch.tool_servers.a_harness_that_reads_a_file_is_handed_its_servers_that_way
@testable import CoworkKit
import Foundation
import Testing

/// A harness that takes its MCP servers from a FILE IN ITS OWN DIRECTORY is
/// handed them that way, per dispatch, and nothing persistent is written to
/// the machine.
///
/// Neither cursor nor grok has a command-line flag for a server. Cursor reads
/// `.cursor/mcp.json` in its workspace; grok reads `.grok/config.toml` in its
/// cwd. The owner's ruling, 2026-09-05: registering servers in those harnesses'
/// own global configs "is against the idea of cowork" — a worker gets exactly
/// what its dispatch names, through the row. So the row says where the file
/// goes and what shape it takes, and cowork writes it for the run.
///
/// ```
///   [cli.cursor]
///   mcp_file        = ".cursor/mcp.json"
///   mcp_file_format = "mcp_servers_json"
///
///   [cli.grok]
///   mcp_file        = ".grok/config.toml"
///   mcp_file_format = "mcp_servers_toml"
/// ```
///
/// **Only ever into a PROVISIONED workspace.** A `.cursor/mcp.json` written into
/// the owner's repository is a file that gets committed. Where the workspace is
/// the caller's, or none, a dispatch naming a server is refused by name rather
/// than the servers silently dropped or the caller's tree written into.
@Suite
struct AHarnessThatReadsAFileIsHandedItsServersThatWayTests {
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let registry: Registry
    private let stage: URL
    private let root: WorkspaceRoot

    init() throws {
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-file-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let rootURL = stage.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        root = try WorkspaceRoot(at: rootURL)
        registry = Registry(records: try FileSystemDispatchRecords(root: stage.appendingPathComponent("records")),
                            owner: Epoch.minted(), outputRoot: stage.appendingPathComponent("records"))
    }

    private static func row(_ path: String, _ format: String) -> String {
        """
        [cli.h]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        workspace_args = ["--cwd", "{workspace}"]
        mcp_file = "\(path)"
        mcp_file_format = "\(format)"

        [mcp.ledger]
        command = "/bin/true"
        args = ["--stdio"]
          [mcp.ledger.env]
          LEDGER_MOOD = "fog"
        """
    }

    // MARK: The row is read

    @Test func `a row says where its harness reads servers from, and in what shape`() throws {
        let configuration = try Configuration.read(source: Self.row(".grok/config.toml", "mcp_servers_toml"))
        let row = try #require(configuration.backends["h"])
        #expect(row.mcpFile == ".grok/config.toml")
        #expect(row.mcpFileFormat == .mcpServersTOML)
        #expect(row.takesToolServers)
        #expect(row.loadsToolServers)
        #expect(row.carriesToolServerEnvironment)
    }

    @Test func `a path without a format, or a format without a path, is refused where written`() {
        #expect(throws: Configuration.Invalid.missingKey(table: "cli.h", key: "mcp_file_format")) {
            try Configuration.read(source: """
                [cli.h]
                executable = "/bin/sh"
                args = ["{task}"]
                task_delivery = "argv"
                mcp_file = ".cursor/mcp.json"
                """)
        }
        #expect(throws: Configuration.Invalid.missingKey(table: "cli.h", key: "mcp_file")) {
            try Configuration.read(source: """
                [cli.h]
                executable = "/bin/sh"
                args = ["{task}"]
                task_delivery = "argv"
                mcp_file_format = "mcp_servers_json"
                """)
        }
    }

    @Test func `an unknown shape is refused naming the shapes there are`() {
        #expect(throws: Configuration.Invalid.self) {
            try Configuration.read(source: Self.row(".x/y", "yaml_of_some_kind"))
        }
    }

    @Test func `a row may load servers through a flag or a file, never both`() {
        #expect(throws: Configuration.Invalid.mcpFileAndMCPArgs(table: "cli.h")) {
            try Configuration.read(source: """
                [cli.h]
                executable = "/bin/sh"
                args = ["{task}"]
                task_delivery = "argv"
                mcp_args = ["--mcp-config", "{mcp_config}"]
                mcp_file = ".cursor/mcp.json"
                mcp_file_format = "mcp_servers_json"
                """)
        }
    }

    @Test func `the path is relative, inside the directory, and names a file`() {
        for bad in ["/etc/mcp.json", "../mcp.json", ".cursor/../../mcp.json", ".cursor/", ""] {
            #expect(throws: Configuration.Invalid.self, "\(bad) was accepted") {
                try Configuration.read(source: Self.row(bad, "mcp_servers_json"))
            }
        }
    }

    // MARK: The two shapes

    @Test func `the toml shape is the one grok reads`() {
        let bytes = ToolServerConfig.document(
            for: [("ledger", ToolServer(command: "/bin/true", arguments: ["--stdio"],
                                        environment: ["LEDGER_MOOD": "fog", "A": "b"]))],
            as: .mcpServersTOML)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(text == """
            [mcp_servers.ledger]
            command = "/bin/true"
            args = ["--stdio"]
            enabled = true

            [mcp_servers.ledger.env]
            A = "b"
            LEDGER_MOOD = "fog"

            """ + "\n", "\(text)")
    }

    @Test func `the json shape is the one already written for a flag harness`() {
        let servers = [("ledger", ToolServer(command: "/bin/true"))]
        #expect(ToolServerConfig.document(for: servers, as: .mcpServersJSON)
            == ToolServerConfig.document(for: servers))
    }

    @Test func `a toml value with a quote or a backslash is escaped, never a second key`() {
        let bytes = ToolServerConfig.document(
            for: [("s", ToolServer(command: "/bin/true", environment: ["K": "say \"hi\"\\\nX = \"forged\""]))],
            as: .mcpServersTOML)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(!text.contains("\nX = "), "\(text)")
        #expect(text.contains(#"K = "say \"hi\"\\\nX = \"forged\"""#), "\(text)")
    }

    // MARK: One directory, one name

    /// Measured with grok: the worker's own cwd is the REAL path, because it is
    /// started inside the directory through a held descriptor, while
    /// `{workspace}` was filled from the standardized spelling that drops
    /// `/private`. Grok took the two for different projects and ignored the
    /// file cowork had written. The path a worker is handed must be the one it
    /// is standing in.
    @Test func `the workspace a worker is told about is spelled as the kernel spells its cwd`() async throws {
        _ = try await dispatcher(Self.row(".grok/config.toml", "mcp_servers_toml"))
            .dispatch(task: "work", backend: "h", workspace: .provisioned,
                      toolServers: ["ledger"], intent: "a spelling test")
        let spawn = try #require(control.spawns.last)
        let told = try #require(spawn.invocation.arguments.drop(while: { $0 != "--cwd" }).dropFirst().first)
        var real = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let kernel = String(cString: realpath(try #require(spawn.workspace?.path), &real))
        #expect(told == kernel, "told \(told), kernel says \(kernel)")
    }

    // MARK: Written per dispatch, into a provisioned workspace, and gone after

    private func dispatcher(_ source: String) throws -> Dispatcher {
        Dispatcher(configuration: try Configuration.read(source: source), registry: registry,
                   control: control, events: { [events] in events },
                   workspaces: FileSystemWorkspaces(), workspaceRoot: root)
    }

    @Test func `the servers are written where the harness reads them, in the worker's own directory`() async throws {
        let id = try await dispatcher(Self.row(".grok/config.toml", "mcp_servers_toml"))
            .dispatch(task: "work", backend: "h", workspace: .provisioned,
                      toolServers: ["ledger"], intent: "a file-harness test")
        let spawn = try #require(control.spawns.last)
        let workspace = try #require(spawn.workspace?.path)
        let file = workspace + "/.grok/config.toml"
        let text = try String(contentsOfFile: file, encoding: .utf8)
        #expect(text.contains("[mcp_servers.ledger]"), "\(text)")
        // AND THE WORKER'S OWN VOICE, the same way every other capable row gets it.
        #expect(text.contains("[mcp_servers.worker]"), "\(text)")
        #expect(text.contains(CoworkExecutable.path()), "\(text)")
        // Owner-only, like every file cowork writes for a dispatch.
        let mode = try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // Nothing on the row's argv points at it: the harness finds it by its own rule.
        #expect(!spawn.invocation.arguments.contains { $0.contains(".grok") })
        _ = id
    }

    @Test func `a caller's own workspace is never written into: refused by name`() async throws {
        let mine = stage.appendingPathComponent("my-repo")
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        await #expect(throws: Dispatcher.Failure.refused(
            .toolServersNeedAProvisionedWorkspace(row: "h", file: ".cursor/mcp.json"))
        ) {
            _ = try await dispatcher(Self.row(".cursor/mcp.json", "mcp_servers_json"))
                .dispatch(task: "work", backend: "h", workspace: .granted(path: mine.path),
                          toolServers: ["ledger"], intent: "a refusal test")
        }
        #expect(!FileManager.default.fileExists(atPath: mine.appendingPathComponent(".cursor").path),
                "the caller's tree was written into")
        #expect(control.spawns.isEmpty, "a refused dispatch spawned a worker")
    }

    @Test func `a dispatch naming nothing on a file row is not refused, and gets its voice`() async throws {
        _ = try await dispatcher(Self.row(".cursor/mcp.json", "mcp_servers_json"))
            .dispatch(task: "work", backend: "h", workspace: .provisioned,
                      intent: "a bare dispatch")
        let workspace = try #require(control.spawns.last?.workspace?.path)
        let text = try String(contentsOfFile: workspace + "/.cursor/mcp.json", encoding: .utf8)
        #expect(text.contains(#""worker""#), "\(text)")
    }

    /// The built-in `worker` server is cowork's own, and its absence is what these
    /// harnesses had before today. So a dispatch that NAMED nothing into a
    /// caller's tree proceeds with no file, rather than being refused over a
    /// server the caller never asked for. Naming one is the line.
    @Test func `a bare dispatch into a caller's workspace proceeds, with no file written there`() async throws {
        let mine = stage.appendingPathComponent("my-other-repo")
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        _ = try await dispatcher(Self.row(".cursor/mcp.json", "mcp_servers_json"))
            .dispatch(task: "work", backend: "h", workspace: .granted(path: mine.path),
                      intent: "a bare dispatch into my tree")
        #expect(control.spawns.count == 1)
        #expect(!FileManager.default.fileExists(atPath: mine.appendingPathComponent(".cursor").path),
                "the caller's tree was written into")
    }

    @Test func `the file is gone once the dispatch settles`() async throws {
        let id = try await dispatcher(Self.row(".grok/config.toml", "mcp_servers_toml"))
            .dispatch(task: "work", backend: "h", workspace: .provisioned,
                      toolServers: ["ledger"], intent: "a settlement test")
        let file = try #require(control.spawns.last?.workspace?.path) + "/.grok/config.toml"
        #expect(FileManager.default.fileExists(atPath: file))
        control.markExited(control.lastSpawned, status: 0)
        events.release()
        _ = await registry.wait(id, for: .seconds(5))
        #expect(!FileManager.default.fileExists(atPath: file), "the servers file outlived its dispatch")
    }
}
//: @use-case:end dispatch.tool_servers.a_harness_that_reads_a_file_is_handed_its_servers_that_way
