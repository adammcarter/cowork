import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// A real launcher, a real backend from the machine's own configuration, and a
/// real file store — the only stage here that spends money.
///
/// Every other stage hands the launcher a scripted process, which is what makes
/// the rest of the suite fast and honest about the code it drives. It also
/// means none of them can answer the one question this stage exists for: does a
/// real agent CLI's output reach disk while it is still working? A scripted
/// process writes and exits in the same instant, so "live" and "at the end" are
/// indistinguishable to it.
public struct LiveBackendStage: Sendable {
  /// What one real dispatch did.
  public struct Run: Sendable {
    public let state: DispatchState
    public let reason: String?
    public let answer: String?
    /// Bytes were on disk at a moment the record carried no ending.
    ///
    /// The claim has to be pinned to a moment the dispatch had NOT finished,
    /// or it is not a claim about live output at all: a run that writes
    /// everything at the very end also has bytes on disk once you look after
    /// it. The watcher below stops at the first sight of bytes and asks the
    /// record only then, in that order.
    public let sawBytesBeforeEnding: Bool
    /// What was on disk the first time any bytes were seen.
    public let bytesWhenFirstSeen: Int
    public let sealedBytes: Int
    /// How long the watcher looked before it saw anything, so a failure says
    /// what was actually watched.
    public let firstSeenAfter: Duration?
  }

  public static let configurationPath = "~/.cowork/config.toml"

  /// The one backend a live run may dispatch, as `<row>/<model>`, e.g.
  /// `codex/gpt-5.6-luna`. Every installed row at its own default model would
  /// spend on backends nobody chose, so a live run names exactly one.
  public static let backendVariable = "COWORK_LIVE_BACKEND"
  /// The effort that backend runs at, when its row takes one.
  public static let effortVariable = "COWORK_LIVE_EFFORT"

  public let backend: String
  /// The model the named backend runs, passed to its row as the caller would.
  public let model: String?
  public let effort: String?
  /// Whether this row names an extractor, and so should leave an answer behind.
  public let extracts: Bool

  private let row: CLI
  private let configuration: any ConfigurationDescribing
  /// The same two sources cowork itself resolves from, in the same order: the
  /// file beside the configuration wins over the shell. Hand-rolling this had
  /// them the other way round, which is a stage that proves a backend works
  /// with credentials the product would not have used.
  private let credentials: ResolvedCredentials

  /// Nil when this machine cannot dispatch the row at all: no such row, the
  /// program is not installed, or the credential it names is not here. None of
  /// those is a failure — a launch refused before a process exists proves
  /// nothing about whether a running worker's bytes reach disk.
  /// The stage for the backend COWORK_LIVE_BACKEND names, read from the same
  /// configuration as ever. Unset or empty, nothing is dispatched: the run is
  /// refused with what to set, never widened to every installed row.
  public static func named(
    in environment: [String: String] = ProcessInfo.processInfo.environment,
  ) throws -> LiveBackendStage? {
    guard let named = environment[backendVariable], !named.isEmpty else {
      throw LiveBackendUnnamed()
    }
    let parts = named.split(separator: "/", maxSplits: 1).map(String.init)
    let effort = environment[effortVariable].flatMap { $0.isEmpty ? nil : $0 }
    return try LiveBackendStage(
      backend: parts[0],
      model: parts.count > 1 ? parts[1] : nil,
      effort: effort,
    )
  }

  public init?(
    backend: String,
    model: String? = nil,
    effort: String? = nil,
    executable: String? = nil,
  ) throws {
    let path = (Self.configurationPath as NSString).expandingTildeInPath
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    let document = try TOMLDocumentReader().read(text)
    guard case let .loaded(loaded) = V1Loader().load(document) else { return nil }

    if let executable {
      var invented = LaunchStage.minimalRow()
      invented.executable = executable
      row = invented
      configuration = MockScriptedConfiguration.oneRow(invented, named: backend)
    } else {
      guard let declared = loaded.clis[backend] as? CLI else { return nil }
      let image = (declared.executable as NSString).expandingTildeInPath
      guard FileManager.default.isExecutableFile(atPath: image) else { return nil }
      if let reference = declared.credential {
        let resolver = ResolvedCredentials(
          file: CredentialFile(besides: path),
          environment: ProcessInfo.processInfo.environment,
        )
        guard let value = try? resolver.value(for: reference), !value.isEmpty else {
          return nil
        }
      }
      row = declared
      configuration = MockScriptedConfiguration.oneRow(declared, named: backend)
    }
    self.backend = backend
    self.model = model
    self.effort = effort
    extracts = row.output != .raw
    credentials = ResolvedCredentials(
      file: CredentialFile(besides: path),
      environment: ProcessInfo.processInfo.environment,
    )
  }

  /// Dispatch, and watch for the first bytes while it is still running.
  ///
  /// The worker is given a throwaway directory of its own. These rows are
  /// configured to act without asking, so a real one started in the repository
  /// would be a real agent with real permissions loose in it.
  public func dispatch(task: String, within bound: Duration = .seconds(600)) async throws -> Run {
    let root = try TemporaryRoot()
    let workspace = root.url.appending(path: "workspace")
    try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    var random = SeededGenerator(seed: 7)
    let id = DispatchID(minting: &random, at: 7)

    let launcher = Launcher(
      configuration: configuration,
      records: records,
      output: output,
      spawner: ProcessSpawner(),
      credentials: credentials,
      coworkExecutable: PackageRoot.product("cowork") ?? "/unused",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
      identifying: MockStatedProcessIdentity(nil),
    )

    let handle = try await launcher.launch(
      LaunchRequest(
        id: id,
        intent: "live capture proof",
        origin: Origin(session: "s_live"),
        invocation: InvocationRequest(
          task: task,
          model: model,
          effort: effort,
          workspace: workspace.path(percentEncoded: false),
        ),
      ),
      as: backend,
    )

    let watcher = Task { await watch(records, output, id, within: bound) }
    let ending = try await handle.settled()
    // The watcher stops itself at the first bytes, or when it reads an ending.
    // Cancelling covers the case where it is mid-sleep as settlement lands, so
    // a finished dispatch never leaves the suite waiting out the bound.
    watcher.cancel()
    let sighting = await watcher.value

    return await Run(
      state: ending.state,
      reason: ending.reason,
      answer: ending.answer,
      sawBytesBeforeEnding: sighting?.running == true,
      bytesWhenFirstSeen: sighting?.bytes ?? 0,
      sealedBytes: (try? output.read(.stdout, of: id).bytes.count) ?? 0,
      firstSeenAfter: sighting?.after,
    )
  }

  private struct Sighting: Sendable {
    let bytes: Int
    /// Whether the record still had no ending when these bytes were seen.
    let running: Bool
    let after: Duration
  }

  /// Stop at the first bytes, and only then ask whether the dispatch had ended.
  ///
  /// That order is the whole point. Reading the record first and the bytes
  /// second would let a dispatch finish in between, and report bytes that
  /// existed only because it had.
  ///
  /// The bound is a safety net, not the plan: settlement cancels this, so the
  /// watcher normally stops the moment the dispatch does. A tight bound looks
  /// like a failure to stream on any backend that simply takes longer to say
  /// its first word than the bound allowed — which is a property of the
  /// backend, and of how many tool servers it dials on the way up, not of
  /// whether cowork wrote what it was given.
  private func watch(
    _ records: FileRecordStore,
    _ output: FileOutputStore,
    _ id: DispatchID,
    within bound: Duration,
  ) async -> Sighting? {
    let started = ContinuousClock.now
    while ContinuousClock.now - started < bound {
      if Task.isCancelled {
        return nil
      }
      try? await Task.sleep(for: .milliseconds(100))
      guard let bytes = try? await output.read(.stdout, of: id).bytes.count, bytes > 0 else {
        // Nothing yet. If it has already ended, nothing is coming.
        if let record = try? await records.read(id), record.ending != nil {
          return nil
        }
        continue
      }
      let running = await (try? records.read(id))?.ending == nil
      return Sighting(bytes: bytes, running: running, after: ContinuousClock.now - started)
    }
    return nil
  }
}
