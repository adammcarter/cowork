import CoworkConfig
import CoworkContract
import CoworkFiles
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The shipped opencode row gives every dispatch a configuration home of its
/// own, built from nothing, so the person's own opencode configuration (its
/// servers, plugins and permissions) never reaches the worker.
@Suite(
  "workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it",
  .timeLimit(.minutes(1)),
)
struct AnOpencodeWorkerReadsOnlyTheConfigurationCoworkHandsItTests {
  // @use-case:workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.the-configuration-home-is-fresh-and-empty
  @Test func `the worker's configuration home is fresh, empty and the dispatch's own`(
  ) async throws {
    let root = try TemporaryRoot()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    let launcher = try Self.launcher(root: root.url, spawner: spawner)

    _ = try await launcher.launch(Self.request(Self.first), as: "opencode")

    let spec = try #require(await spawner.specs.first)
    let home = try #require(spec.environment["XDG_CONFIG_HOME"])
    #expect(home.hasPrefix(root.url.appending(path: "dispatches/\(Self.first.value)/").path))
    // Nothing but the other homes' own directories, which live inside it.
    let contents = try FileManager.default.contentsOfDirectory(atPath: home)
    let others = Set(Self.furtherHomes.compactMap { spec.environment[$0] })
    #expect(contents.allSatisfy { others.contains(home + "/" + $0) })
    #expect(spec.environment["OPENCODE_CONFIG_CONTENT"] != nil)
  }

  // @use-case:end workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.the-configuration-home-is-fresh-and-empty

  // @use-case:workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.each-dispatch-gets-its-own-home
  @Test func `two dispatches on the row get two homes`() async throws {
    let root = try TemporaryRoot()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    let launcher = try Self.launcher(root: root.url, spawner: spawner)

    _ = try await launcher.launch(Self.request(Self.first), as: "opencode")
    _ = try await launcher.launch(Self.request(Self.second), as: "opencode")

    let homes = await spawner.specs.compactMap { $0.environment["XDG_CONFIG_HOME"] }
    #expect(homes.count == 2)
    #expect(Set(homes).count == 2)
    #expect(homes.last?.contains(Self.second.value) == true)
  }

  // @use-case:end workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.each-dispatch-gets-its-own-home

  // @use-case:workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.the-data-home-is-fresh-and-empty
  @Test func `the worker's data home is fresh, empty and inside the dispatch's home`(
  ) async throws {
    let root = try TemporaryRoot()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    let launcher = try Self.launcher(root: root.url, spawner: spawner)

    _ = try await launcher.launch(Self.request(Self.first), as: "opencode")

    let environment = try #require(await spawner.specs.first).environment
    let configuration = try #require(environment["XDG_CONFIG_HOME"])
    for variable in Self.furtherHomes {
      let directory = try #require(environment[variable])
      #expect(directory.hasPrefix(configuration + "/"))
      #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
    }
  }

  // @use-case:end workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.the-data-home-is-fresh-and-empty

  // @use-case:workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.a-stored-key-home-in-the-env-is-replaced
  @Test func `a data home the row's env names is replaced by the dispatch's own`(
  ) async throws {
    let root = try TemporaryRoot()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    var row = try Self.templateRow()
    row.environment["XDG_DATA_HOME"] = "/stand-in/with/stored/keys"
    let launcher = try Self.launcher(root: root.url, spawner: spawner, row: row)

    _ = try await launcher.launch(Self.request(Self.first), as: "opencode")

    let data = try #require(await spawner.specs.first?.environment["XDG_DATA_HOME"])
    #expect(data != "/stand-in/with/stored/keys")
    #expect(data.hasPrefix(root.url.appending(path: "dispatches/\(Self.first.value)/").path))
  }

  // @use-case:end workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.a-stored-key-home-in-the-env-is-replaced

  // @use-case:workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.every-turn-gets-the-same-homes
  @Test func `a resumed turn's process gets the same homes as the first`() async throws {
    let root = try TemporaryRoot()
    // The records a file store would keep; the homes go beside them.
    try FilePermissions.createDirectory(at: root.url.appending(path: "dispatches"))
    try FilePermissions
      .createDirectory(at: root.url.appending(path: "dispatches/\(Self.first.value)"))
    let records = MemoryRecordStore()
    let spawner = MockSpawner(fallback: .init(stdout: Self.oneStep))
    let launcher = try Launcher(
      configuration: MockScriptedConfiguration.oneRow(Self.templateRow(), named: "opencode"),
      records: records,
      output: MemoryOutputStore(records: records),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      clock: ManualClock(),
      homes: isolatedHomes(root: root.url),
    )
    var request = Self.request(Self.first)
    request.conversation = .streamJSON
    let handle = try await launcher.launch(request, as: "opencode")
    let awaited = await records.until { Self.awaits($0, Self.first) }
    #expect(awaited)
    if awaited {
      _ = try await records.converse(Self.first, .reply(expected: 1, text: "next"))
      try await (handle as? any ConversationInput)?.send(ConversationFrame(
        turn: 2,
        message: "next",
      ))
      await spawner.spawned(2)
      let specs = await spawner.specs
      for variable in ["XDG_CONFIG_HOME", "XDG_DATA_HOME"] {
        #expect(specs.first?.environment[variable] != nil)
        #expect(specs.first?.environment[variable] == specs.last?.environment[variable])
      }
      await (handle as? any ConversationInput)?.closeInput()
    } else {
      await handle.cancel()
    }
  }

  // @use-case:end workers.tool-servers.an-opencode-worker-reads-only-the-configuration-cowork-hands-it#unit-tests.every-turn-gets-the-same-homes
}

// MARK: - Helpers

private extension AnOpencodeWorkerReadsOnlyTheConfigurationCoworkHandsItTests {
  static let furtherHomes = ["XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"]
  static let first = RecordStage.mint(seed: 61)
  static let second = RecordStage.mint(seed: 62)

  static func request(_ id: DispatchID) -> LaunchRequest {
    LaunchRequest(
      id: id,
      intent: "isolated configuration",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first"),
    )
  }

  static func launcher(root: URL, spawner: MockSpawner, row: CLI? = nil) throws -> Launcher {
    let records = FileRecordStore(root: root)
    return try Launcher(
      configuration: MockScriptedConfiguration.oneRow(row ?? templateRow(), named: "opencode"),
      records: records,
      output: FileOutputStore(root: root),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      clock: ManualClock(),
    )
  }

  /// One whole opencode step answering "hi" in session ses-1.
  static let oneStep = Data([
    #"{"type":"step_start","sessionID":"ses-1","part":{"messageID":"m","type":"step-start"}}"#,
    #"{"type":"text","sessionID":"ses-1","part":{"messageID":"m","type":"text","text":"hi"}}"#,
    #"{"type":"step_finish","sessionID":"ses-1","part":{"messageID":"m","type":"step-finish","#
      + #""reason":"stop"}}"#,
  ].map { $0 + "\n" }.joined().utf8)

  /// Whether `id` is durably awaiting the caller after its first turn.
  static func awaits(_ records: isolated MemoryRecordStore, _ id: DispatchID) -> Bool {
    let journal = records.read(id)?.conversation
    return journal?.phase == .awaiting && journal?.turn == 1
  }

  /// The row the shipped template declares, loaded as a user's configuration would be.
  static func templateRow() throws -> CLI {
    let url = PackageRoot.url.appending(path: "templates/opencode.toml.template")
    let text = try String(contentsOf: url, encoding: .utf8)
    let document = try TOMLDocumentReader().read("schema = 1\n" + text)
    let outcome = V1Loader().load(document)
    let configuration = try #require(outcome.configuration, "\(outcome)")
    return try #require(configuration.clis["opencode"] as? CLI)
  }
}
