import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation

/// Launches of the shipped configuration's rows, run by a program that keeps what
/// it was handed: argv, stdin, the tool server carrier and the standing file.
/// Nothing is started; the real spawn of a configured row is proven by the
/// e2e journeys under scripts/tests/e2e.
public struct FullConfigurationLaunchStage: Sendable {
  public let root: TemporaryRoot
  public let row: CLI
  public let records: FileRecordStore
  public let files: LaunchFileWriter
  public let name: String
  public let task = "task 雪\n$(never execute)"
  private let configuration: Configuration
  private let launcher: Launcher
  private let spawner: MockProgramSpawner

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
    workspace = workspaces.appending(path: RecordStage.mint(seed: 1).value).path
    files = LaunchFileWriter(records: records, scratch: root.url.path)
    spawner = MockProgramSpawner()
    launcher = Launcher(
      configuration: configuration,
      records: records,
      output: FileOutputStore(root: root.url),
      spawner: spawner,
      credentials: EnvironmentCredentials(["NVIDIA_API_KEY": "fake-proof-credential"]),
      coworkExecutable: "/unused",
      files: files,
      clock: ManualClock(),
    )
  }

  public func run(turn: Int, transcript: URL) async throws -> Ending {
    let request = LaunchRequest(
      id: RecordStage.mint(seed: UInt64(turn)),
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
        RecordStage.mint(seed: 1),
        request: request,
        configuration: configuration,
      ).request
    }
    try FileManager.default.createDirectory(
      at: root.url,
      withIntermediateDirectories: true,
    )
    try Data().write(to: URL(fileURLWithPath: row.executable))
    await spawner.next(program(turn: turn, transcript: transcript))
    return try await launcher.launch(prepared, as: name).settled()
  }

  public func carrier(turn: Int) -> String? {
    row.mcpFile.map { workspace + "/" + $0 }
      ??
      (name == "claude" ? files
        .toolServerConfigPath(for: RecordStage.mint(seed: UInt64(turn))) : nil)
  }

  /// The carrier cowork writes for this turn: under its own records, never in
  /// the workspace the worker is pointed at.
  public func standingCarrier(turn: Int) -> String? {
    guard row.standingFile != nil else { return nil }
    return files.standingDirectory(for: RecordStage.mint(seed: UInt64(turn)))
      + "/.cowork-standing.md"
  }

  public func capture(_ field: String, turn: Int) -> URL {
    root.url.appending(path: field + "-" + String(turn))
  }
}

private extension FullConfigurationLaunchStage {
  /// What the configured program does: keeps argv and stdin, copies the
  /// carrier, checks the standing file, then prints the transcript. Each
  /// failed check exits with the code the shell script it replaced used.
  func program(turn: Int, transcript: URL) -> MockProgramHandle.Program {
    let stage = self
    return { process in
      let arguments = process.spec.arguments.map { Data($0.utf8) + Data([0]) }
      try? arguments.reduce(Data(), +).write(to: stage.capture("argv", turn: turn))
      try? await process.readToEnd().write(to: stage.capture("stdin", turn: turn))
      if let carrier = stage.carrier(turn: turn) {
        guard let bytes = FileManager.default.contents(atPath: carrier) else { return .exited(71) }
        try? bytes.write(to: stage.capture("carrier", turn: turn))
      }
      if let standing = stage.standingCarrier(turn: turn) {
        let text = FileManager.default.contents(atPath: standing)
          .map { String(decoding: $0, as: UTF8.self) }
        guard text == DenialRule.ahead(of: "standing 雪") else { return .exited(72) }
        guard !stage.workspaceHolds("standing 雪") else { return .exited(73) }
      }
      guard let printed = FileManager.default.contents(atPath: transcript.path) else {
        return .exited(1)
      }
      await process.say(printed)
      return .exited(0)
    }
  }

  /// Whether any file under the workspace holds `text`.
  func workspaceHolds(_ text: String) -> Bool {
    let files = FileManager.default.enumerator(atPath: workspace)?.allObjects as? [String] ?? []
    return files.contains { path in
      FileManager.default.contents(atPath: workspace + "/" + path)
        .map { String(decoding: $0, as: UTF8.self).contains(text) } ?? false
    }
  }
}
