import CoworkConfig
import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A file row's servers file is written into the provisioned workspace before
/// spawn and removed once the dispatch settles; a flag row's goes beside the
/// record and fills {mcp_config}.
@Suite("workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement")
struct AServersFileIsWrittenBeforeLaunchAndGoneAtSettlementTests {
  // @use-case:workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.new-launch-directories-and-files-are-private-from-creation
  @Test func `new launch directories and files are private from creation`() async throws {
    let root = try TemporaryRoot()
    let original = try FileManager.default
      .attributesOfItem(atPath: root.url.path)[.posixPermissions] as? Int
    let target = root.url.appending(path: "workspace/nested/mcp.json")
    let records = MemoryRecordStore()
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    let writer: any LaunchFileWriting = LaunchFileWriter(records: records)
    try await writer.write("private", to: target.path, for: id)
    for (path, mode) in [
      (root.url.appending(path: "workspace").path, 0o700),
      (target.deletingLastPathComponent().path, 0o700),
      (target.path, 0o600),
    ] {
      let actual = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
      #expect(actual == mode, "\(path) must start private")
    }
    #expect(try FileManager.default
      .attributesOfItem(atPath: root.url.path)[.posixPermissions] as? Int == original)
    _ = try await writer.removeAll(for: id)
  }

  // @use-case:end workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.new-launch-directories-and-files-are-private-from-creation

  // @use-case:workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.cleanup-only-removes-the-regular-file-this-launch-wrote
  @Test(arguments: [
    "original",
    "replacement",
    "symlink",
    "directory",
    "ancestor",
  ])
  func `cleanup only removes the regular file this launch wrote`(change: String) async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let target = root.url.appending(path: "workspace/mcp.json")
    let victim = root.url.appending(path: "victim/mcp.json")
    try FileManager.default.createDirectory(
      at: victim.deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    try Data("victim".utf8).write(to: victim)
    let records = MemoryRecordStore()
    try await records.create(RecordStage.record(id))
    let writer: any LaunchFileWriting = LaunchFileWriter(records: records)
    try await writer.write("ours", to: target.path, for: id)
    switch change {
    case "replacement":
      try Data("replacement".utf8).write(to: target, options: .atomic)
    case "symlink":
      try FileManager.default.removeItem(at: target)
      try FileManager.default.createSymbolicLink(at: target, withDestinationURL: victim)
    case "directory":
      try FileManager.default.removeItem(at: target)
      try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
    case "ancestor":
      let parent = target.deletingLastPathComponent()
      try FileManager.default.moveItem(at: parent, to: root.url.appending(path: "old"))
      try FileManager.default.createSymbolicLink(
        at: parent,
        withDestinationURL: victim
          .deletingLastPathComponent(),
      )
    default: break
    }
    _ = try await writer.removeAll(for: id)
    #expect(FileManager.default.fileExists(atPath: target.path) == (change != "original"))
    #expect(try Data(contentsOf: victim) == Data("victim".utf8))
    if change == "replacement" {
      #expect(try Data(contentsOf: target) == Data("replacement".utf8))
    }
    if change == "ancestor" {
      let original = root.url.appending(path: "old/mcp.json")
      #expect(!FileManager.default.fileExists(atPath: original.path))
    }
  }

  // @use-case:end workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.cleanup-only-removes-the-regular-file-this-launch-wrote

  // @use-case:workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.the-file-exists-with-the-resolved-contents-at-spawn-and-is-gone-after-settlement
  @Test func `the file exists with the resolved contents at spawn, and is gone after settlement`(
  ) async throws {
    var row = LaunchStage.minimalRow().declaring(ToolServerRevision.served)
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

  // @use-case:end workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.the-file-exists-with-the-resolved-contents-at-spawn-and-is-gone-after-settlement

  // @use-case:workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.without-a-provisioned-workspace-the-launch-is-refused-by-name-and-the-record-ends
  @Test func `without a provisioned workspace the launch is refused by name and the record ends`(
  ) async throws {
    var row = LaunchStage.minimalRow().declaring(ToolServerRevision.served)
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

  // @use-case:end workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.without-a-provisioned-workspace-the-launch-is-refused-by-name-and-the-record-ends

  // @use-case:workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.a-flag-row-gets-its-servers-file-beside-the-record-and-mcp-config-filled-with-it
  @Test func `a flag row gets its servers file beside the record and {mcp_config} filled with it`(
  ) async throws {
    var row = LaunchStage.minimalRow().declaring(ToolServerRevision.served)
    row.mcpArgs = ["--mcp-config", "{mcp_config}"]
    row.mcpServerArgs = ["--allowed-tools", "mcp__{mcp_name}"]
    let stage = LaunchStage(row: row, servers: ["xcode": ToolServer(command: "/x")])
    _ = try await (stage.launch(stage.request(toolServers: [.init(name: "xcode")]))).settled()
    let spec = try #require(await stage.spawner.specs.first)
    let path = stage.files.toolServerConfigPath(for: stage.id)
    #expect(spec.arguments == [
      "-p", DenialRule.ahead(of: "do the thing", talksBack: true), "--mcp-config", path,
      "--allowed-tools", "mcp__worker", "--allowed-tools", "mcp__xcode",
    ])
    #expect(stage.files.written(for: stage.id)[path]?.contains("mcpServers") == true)
  }

  // @use-case:end workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.a-flag-row-gets-its-servers-file-beside-the-record-and-mcp-config-filled-with-it

  // @use-case:workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.a-file-that-cannot-be-written-refuses-the-launch-by-path-and-ends-the-record
  @Test func `a file that cannot be written refuses the launch by path and ends the record`(
  ) async throws {
    var row = LaunchStage.minimalRow().declaring(ToolServerRevision.served)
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
  // @use-case:end workers.launch.a-servers-file-is-written-before-launch-and-gone-at-settlement#unit-tests.a-file-that-cannot-be-written-refuses-the-launch-by-path-and-ends-the-record
}
