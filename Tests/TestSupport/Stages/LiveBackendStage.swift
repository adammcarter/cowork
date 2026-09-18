import CoworkConfig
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
  /// What one real dispatch did, sampled while it ran.
  public struct Run: Sendable {
    public let state: DispatchState
    public let reason: String?
    public let answer: String?
    /// The most bytes seen on disk at any point BEFORE the dispatch ended.
    public let bytesWhileRunning: Int
    public let sealedBytes: Int
    /// Every sample taken, for a failure message that says what was watched.
    public let samples: [Int]
  }

  public static let configurationPath = "~/.cowork/config.toml"

  public let backend: String
  /// Whether this row names an extractor, and so should leave an answer behind.
  public let extracts: Bool

  private let row: CLI
  private let configuration: any ConfigurationDescribing
  private let secrets: [String: String]

  /// Nil when the machine has no such row: a backend nobody configured is not a
  /// failure, it is a test that does not apply here.
  public init?(backend: String, executable: String? = nil) throws {
    let path = (Self.configurationPath as NSString).expandingTildeInPath
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    let document = try TOMLDocumentReader().read(text)
    guard case let .loaded(loaded) = CompatibleLoader().load(document) else { return nil }

    if let executable {
      var invented = LaunchStage.minimalRow()
      invented.executable = executable
      row = invented
      configuration = ScriptedConfiguration.oneRow(invented, named: backend)
    } else {
      guard let declared = loaded.clis[backend] as? CLI else { return nil }
      // A row for a program this machine does not have is not a failure here:
      // it is a backend nobody can dispatch to, so there is nothing to prove.
      let image = (declared.executable as NSString).expandingTildeInPath
      guard FileManager.default.isExecutableFile(atPath: image) else { return nil }
      // Nor can a row be dispatched when the credential it names is not on this
      // machine: the launch is refused before a process exists, which proves
      // nothing about whether a running worker's bytes reach disk.
      if let reference = declared.credential {
        let available = ProcessInfo.processInfo.environment[reference.variable]
          ?? Self.environmentFile()[reference.variable]
        guard available?.isEmpty == false else { return nil }
      }
      row = declared
      configuration = ScriptedConfiguration.oneRow(declared, named: backend)
    }
    self.backend = backend
    extracts = row.output != .raw
    // cowork resolves a credential from the file beside the configuration as
    // well as the shell, and the shell a test runs in has neither.
    secrets = ProcessInfo.processInfo.environment
      .merging(Self.environmentFile()) { shell, _ in shell }
  }

  /// `~/.cowork/.env`, in the same NAME=value grammar cowork reads.
  private static func environmentFile() -> [String: String] {
    let path = ((Self.configurationPath as NSString).deletingLastPathComponent as NSString)
      .appendingPathComponent(".env")
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
    return text.split(separator: "\n").reduce(into: [:]) { found, line in
      guard let split = line.firstIndex(of: "=") else { return }
      found[String(line[line.startIndex ..< split])] = String(line[line.index(after: split)...])
    }
  }

  /// Dispatch, then watch the store until the worker settles.
  ///
  /// The sampling is deliberately crude — poll the store, keep the largest
  /// count seen before the ending arrived. It does not need to be precise to
  /// answer the question: a run that writes only at the end samples zero every
  /// time, however often it is asked.
  public func dispatch(task: String) async throws -> Run {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    var random = SeededGenerator(seed: 7)
    let id = DispatchID(minting: &random, at: 7)

    let launcher = Launcher(
      configuration: configuration,
      records: records,
      output: output,
      spawner: ProcessSpawner(),
      credentials: EnvironmentCredentials(secrets),
      coworkExecutable: PackageRoot.product("cowork") ?? "/unused",
      files: MemoryLaunchFiles(),
      identifying: StatedProcessIdentity(nil),
    )

    let handle = try await launcher.launch(
      LaunchRequest(
        id: id,
        intent: "live capture proof",
        origin: Origin(session: "s_live"),
        invocation: InvocationRequest(task: task),
      ),
      as: backend,
    )

    let watching = Task { await sample(output, id) }
    let ending = try await handle.settled()
    let samples = await watching.value

    return await Run(
      state: ending.state,
      reason: ending.reason,
      answer: ending.answer,
      bytesWhileRunning: samples.max() ?? 0,
      sealedBytes: (try? output.read(.stdout, of: id).bytes.count) ?? 0,
      samples: samples,
    )
  }

  private func sample(_ output: FileOutputStore, _ id: DispatchID) async -> [Int] {
    var seen: [Int] = []
    for _ in 0 ..< 120 {
      try? await Task.sleep(for: .milliseconds(500))
      guard let bytes = try? await output.read(.stdout, of: id).bytes.count else { continue }
      seen.append(bytes)
      if Task.isCancelled {
        break
      }
    }
    return seen
  }
}
