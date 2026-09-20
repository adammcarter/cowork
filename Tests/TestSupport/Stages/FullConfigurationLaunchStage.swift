import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation

/// Real fake-shell launches preserve the configuration's argument declarations, without vendor calls.
public struct FullConfigurationLaunchStage: Sendable {
  public let root: TemporaryRoot
  public let row: CLI
  public let records: FileRecordStore
  public let files: LaunchFileWriter
  public let name: String
  public let task = "task 雪\n$(never execute)"
  private let configuration: Configuration
  private let launcher: Launcher

  public let workspace: String

  public init(name: String) throws {
    self.name = name
    root = try TemporaryRoot()
    let loaded = try FullConfiguration.load()
    guard var row = loaded.clis[name] as? CLI else { throw CocoaError(.fileReadCorruptFile) }
    row.executable = root.url.appending(path: "fake-cli").path
    row.credential = nil
    if let isolation = row.isolation {
      row.isolation = Isolation(variable: isolation.variable, seed: "")
    }
    self.row = row
    configuration = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      providers: loaded.providers,
      clis: [name: row],
      servers: ["x": ToolServer(command: "/bin/echo", args: ["hello"])],
    )
    records = FileRecordStore(root: root.url.resolvingSymlinksInPath())
    guard let workspaces = records.workspaceRoot else { throw CocoaError(.fileReadCorruptFile) }
    workspace = workspaces.appending(path: WaitStage.mint(seed: 1).value).path
    files = LaunchFileWriter(records: records, scratch: root.url.path)
    launcher = Launcher(
      configuration: configuration,
      records: records,
      output: FileOutputStore(root: root.url),
      spawner: ProcessSpawner(),
      credentials: EnvironmentCredentials(["NVIDIA_API_KEY": "fake-proof-credential"]),
      coworkExecutable: "/unused",
      files: files,
    )
  }

  public func run(turn: Int, transcript: URL) async throws -> Ending {
    let request = LaunchRequest(
      id: WaitStage.mint(seed: UInt64(turn)),
      intent: "configured argv",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(
        task: task,
        model: turn == 1 ? (name == "opencode" ? "nvidia/chosen" : "chosen") : nil,
        effort: turn == 1 && row.effortArgs != nil ? "low" : nil,
      ),
      provider: turn == 1 && name == "opencode" ? "nvidia" : nil,
      toolServers: turn == 1 && row.supportsToolServers ? [ToolServerRequest(name: "x")] : [],
      standingText: row.standingFile == nil ? nil : "standing 雪",
      provisionWorkspace: turn == 1,
    )
    let prepared = if turn == 1 {
      request
    } else {
      try await records.followUp(
        WaitStage.mint(seed: 1),
        request: request,
        configuration: configuration,
      ).request
    }
    try writeScript(turn: turn, transcript: transcript)
    return try await launcher.launch(prepared, as: name).settled()
  }

  public func carrier(turn: Int) -> String? {
    row.mcpFile.map { workspace + "/" + $0 }
      ??
      (name == "claude" ? files
        .toolServerConfigPath(for: WaitStage.mint(seed: UInt64(turn))) : nil)
  }

  /// The carrier cowork writes for this turn: under its own records, never in
  /// the workspace the worker is pointed at.
  public func standingCarrier(turn: Int) -> String? {
    guard row.standingFile != nil else { return nil }
    return files.standingDirectory(for: WaitStage.mint(seed: UInt64(turn)))
      + "/.cowork-standing.md"
  }

  public func capture(_ field: String, turn: Int) -> URL {
    root.url.appending(path: field + "-" + String(turn))
  }
}

private extension FullConfigurationLaunchStage {
  func writeScript(turn: Int, transcript: URL) throws {
    var program = "#!/bin/sh\nprintf '%s\\0' \"$@\" > " + Self
      .quote(capture("argv", turn: turn).path)
      + "\n/bin/cat > " + Self.quote(capture("stdin", turn: turn).path) + "\n"
    if let carrier = carrier(turn: turn) {
      program += "/bin/cp " + Self.quote(carrier) + " "
        + Self.quote(capture("carrier", turn: turn).path) + " || exit 71\n"
    }
    if let standing = standingCarrier(turn: turn) {
      // Cowork's own denial rule stands in front of the caller's prose.
      program += "test \"$(/bin/cat " + Self.quote(standing)
        + ")\" = " + Self.quote(DenialRule.ahead(of: "standing 雪")) + " || exit 72\n"
      // Nothing of the caller's prose may be anywhere under the workspace.
      program += "! /usr/bin/grep -rqlF " + Self.quote("standing 雪") + " "
        + Self.quote(workspace) + " || exit 73\n"
    }
    program += "/bin/cat " + Self.quote(transcript.path) + "\n"
    try program.write(toFile: row.executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: row.executable)
  }

  static func quote(_ word: String) -> String {
    "'" + word.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
  }
}
