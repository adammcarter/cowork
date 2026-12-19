import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

public struct LaunchChoicesStage: Sendable {
  public let records = MemoryRecordStore()
  public let workspaces = MemoryWorkspaces()
  public let spawner: MockSpawner
  /// The clock a scripted worker lingers on; nothing turns it unless the test
  /// does, so a worker that lingers ends when the test says so.
  public let clock: ManualClock
  public let configuration: Configuration
  public var launcher: any Launching {
    Launcher(
      configuration: configuration,
      records: records,
      output: MemoryOutputStore(records: records),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/cowork",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
      workspaces: workspaces,
    )
  }

  public init(
    row: CLI = LaunchChoicesStage.row(),
    general: Attachment = .detached,
    script: MockSpawner.Script = .init(),
    clock: ManualClock = ManualClock(),
  ) {
    self.clock = clock
    configuration = Configuration(
      schemaVersion: 1,
      general: General(attachment: general),
      providers: [:],
      clis: ["c": row],
      servers: [:],
    )
    spawner = MockSpawner(fallback: script, clock: clock)
  }

  public static func row() -> CLI {
    var row = LaunchStage.minimalRow()
    row.modelArgs = ["--model", "{model}"]
    row.effortArgs = ["--effort", "{effort}"]
    row.resumeArgs = ["--resume", "{resume}", "{task}"]
    row.standingFile = "{workspace}/.cowork-standing.md"
    row.standingArgs = ["--standing", "{standing_file}"]
    row.continuationField = "session"
    return row
  }

  public func request(
    seed: UInt64 = 1,
    model: String? = nil,
    effort: String? = nil,
    workspace: String? = nil,
    standing: String? = nil,
    toolServers: [ToolServerRequest]? = nil,
    acknowledgement: BackendTransition? = nil,
  ) -> LaunchRequest {
    LaunchRequest(
      id: RecordStage.mint(seed: seed),
      intent: "Work",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(
        task: "Work",
        model: model,
        effort: effort,
        workspace: workspace,
      ),
      toolServers: toolServers ?? [],
      standingText: standing,
      acknowledgeChangedBackend: acknowledgement,
      toolServersSpecified: toolServers != nil,
    )
  }

  public func launch(
    tags: [String] = [],
    workers: Attachment? = nil,
    provision: Bool = false,
    teardown: TeardownPolicy? = nil,
    conversation: ConversationMode? = nil,
  ) async throws -> any LaunchHandle {
    try await launcher.launch(LaunchRequest(
      id: RecordStage.mint(seed: 1),
      intent: "Work",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "Work"),
      conversation: conversation,
      tags: tags,
      workers: workers,
      teardown: teardown,
      provisionWorkspace: provision,
    ), as: "c")
  }

  public func predecessor(tornDown: Bool = false, handle: String = "handle")
    async throws -> Record
  {
    var record = Record(
      id: RecordStage.mint(seed: 1),
      backend: "c",
      intent: "Old",
      origin: Origin(session: "s"),
      startedAt: Date(),
      tags: ["Old"],
      continuation: handle,
      ending: Ending(state: .succeeded, at: Date()),
    )
    let fingerprints = backendFingerprinter()
    let snapshot = try fingerprints.snapshot("c", in: configuration)
    record.launchFacts = try LaunchFacts(
      model: "m",
      effort: "deep",
      workspace: "/prior",
      toolServers: [StoredToolServer(
        name: "search",
        environment: ["A": "B"],
      )],
      standingPresent: true,
      backendFingerprint: fingerprints.fingerprint("c", in: configuration),
      workers: "attached",
      provisionedWorkspace: tornDown ? WorkspaceLease(
        path: "/prior",
        device: 1,
        inode: 2,
      ) : nil,
      teardown: tornDown ? TeardownPolicy(command: ["/bin/true"]) :
        nil,
      backendSnapshot: snapshot,
    )
    try await records.create(record)
    return record
  }
}
