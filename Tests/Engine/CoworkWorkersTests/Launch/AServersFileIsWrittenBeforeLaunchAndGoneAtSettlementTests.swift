//: @use-case:workers.launch.a_servers_file_is_written_before_launch_and_gone_at_settlement
import CoworkConfig
import CoworkRecords
import Testing
import TestSupport
@testable import CoworkWorkers

/// A file row's servers file is written into the provisioned workspace before
/// spawn and removed once the dispatch settles; a flag row's goes beside the
/// record and fills {mcp_config}.
@Suite("workers.launch.a_servers_file_is_written_before_launch_and_gone_at_settlement")
struct AServersFileIsWrittenBeforeLaunchAndGoneAtSettlementTests {
  @Test func `the file exists with the resolved contents at spawn, and is gone after settlement`(
  ) async throws {
    var row = LaunchStage.minimalRow()
    row.mcpFile = ".cursor/mcp.json"
    row.mcpFileFormat = .mcpServersJSON
    let stage = LaunchStage(
      row: row,
      script: .init(lingers: .seconds(5)),
      servers: ["xcode": ToolServer(command: "/usr/local/bin/xcode-bridge")],
    )
    let request = stage.request(
      workspace: "/private/var/w", toolServers: [.init(name: "xcode")], provisioned: true,
    )
    let handle = try await stage.launch(request)
    let contents = try #require(stage.files
      .written(for: stage.id)["/private/var/w/.cursor/mcp.json"])
    #expect(contents.contains("xcode-bridge"))
    #expect(contents.contains("\"worker\""))
    #expect(!stage.files.wasRemoved(stage.id), "still there while the worker runs")
    await handle.cancel()
    _ = try await handle.settled()
    #expect(stage.files.wasRemoved(stage.id))
  }

  @Test func `without a provisioned workspace the launch is refused by name and the record ends`(
  ) async throws {
    var row = LaunchStage.minimalRow()
    row.mcpFile = ".cursor/mcp.json"
    row.mcpFileFormat = .mcpServersJSON
    let stage = LaunchStage(row: row, servers: ["xcode": ToolServer(command: "/x")])
    let expected = LaunchRefusal
      .toolServers(.fileNeedsAProvisionedWorkspace(file: ".cursor/mcp.json"))
    await #expect(throws: expected) {
      try await stage.launch(stage.request(
        workspace: "/caller/own", toolServers: [.init(name: "xcode")], provisioned: false,
      ))
    }
    #expect(await stage.records.read(stage.id)?.state == .failed)
    #expect(stage.files.written(for: stage.id).isEmpty)
  }

  @Test func `a flag row gets its servers file beside the record and {mcp_config} filled with it`(
  ) async throws {
    var row = LaunchStage.minimalRow()
    row.mcpArgs = ["--mcp-config", "{mcp_config}"]
    row.mcpServerArgs = ["--allowed-tools", "mcp__{mcp_name}"]
    let stage = LaunchStage(row: row, servers: ["xcode": ToolServer(command: "/x")])
    _ = try await (stage.launch(stage.request(toolServers: [.init(name: "xcode")]))).settled()
    let spec = try #require(await stage.spawner.specs.first)
    let path = stage.files.toolServerConfigPath(for: stage.id)
    #expect(spec.arguments == [
      "-p", "do the thing", "--mcp-config", path,
      "--allowed-tools", "mcp__worker", "--allowed-tools", "mcp__xcode",
    ])
    #expect(stage.files.written(for: stage.id)[path]?.contains("mcpServers") == true)
  }

  @Test func `a file that cannot be written refuses the launch by path and ends the record`(
  ) async throws {
    var row = LaunchStage.minimalRow()
    row.mcpFile = ".cursor/mcp.json"
    row.mcpFileFormat = .mcpServersJSON
    let stage = LaunchStage(row: row, servers: ["xcode": ToolServer(command: "/x")])
    stage.files.refusing = ["/private/var/w/.cursor/mcp.json"]
    var refused: LaunchRefusal?
    do {
      _ = try await stage.launch(stage.request(
        workspace: "/private/var/w", toolServers: [.init(name: "xcode")], provisioned: true,
      ))
    } catch {
      refused = error
    }
    guard case let .unwritable(path, _)? = refused else {
      Issue.record("expected unwritable, got \(String(describing: refused))")
      return
    }
    #expect(path == "/private/var/w/.cursor/mcp.json")
    #expect(await stage.records.read(stage.id)?.state == .failed)
  }
}

//: @use-case:end workers.launch.a_servers_file_is_written_before_launch_and_gone_at_settlement
