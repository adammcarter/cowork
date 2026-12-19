import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

/// Each variable a row names in `isolate.also` gets an empty, private
/// directory of its own inside the dispatch's one isolated home.
@Suite(
  "workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own",
  .timeLimit(.minutes(1)),
)
struct AnIsolatedRowCanGiveMoreVariablesHomesOfTheirOwnTests {
  // @use-case:workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#unit-tests.each-variable-gets-its-own-empty-directory
  @Test func `each also variable names its own empty, private directory inside the home`(
  ) async throws {
    let root = try TemporaryRoot()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    var row = try Self.row(root: root)
    row.environment = ["TEST_DATA": "/somewhere/else"]
    let launcher = Self.launcher(row, root: root.url, spawner: spawner)

    _ = try await launcher.launch(Self.request(Self.first), as: "c")

    let environment = try #require(await spawner.specs.first).environment
    let home = try #require(environment["TEST_HOME"])
    #expect(try String(contentsOfFile: home + "/seed.json", encoding: .utf8) == "seed")
    let data = try #require(environment["TEST_DATA"])
    let state = try #require(environment["TEST_STATE"])
    #expect(data != state)
    for directory in [data, state] {
      #expect(directory.hasPrefix(home + "/"))
      #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
      let mode = try FileManager.default.attributesOfItem(atPath: directory)[.posixPermissions]
      #expect(mode as? Int == 0o700)
    }
  }

  // @use-case:end workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#unit-tests.each-variable-gets-its-own-empty-directory

  // @use-case:workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#unit-tests.a-continuation-gets-the-same-directories
  @Test func `a continuation given the earlier home names the same directories`(
  ) async throws {
    let root = try TemporaryRoot()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    let records = FileRecordStore(root: root.url)
    let launcher = try Self.launcher(Self.row(root: root), root: root.url, spawner: spawner)
    _ = try await launcher.launch(Self.request(Self.first), as: "c")
    let lease = try #require(try await records.read(Self.first)?.launchFacts?.isolatedHome)

    var next = Self.request(Self.second)
    next.inheritedIsolatedHome = lease
    _ = try await launcher.launch(next, as: "c")

    let specs = await spawner.specs
    #expect(specs.count == 2)
    for variable in ["TEST_HOME", "TEST_DATA", "TEST_STATE"] {
      #expect(specs.first?.environment[variable] != nil)
      #expect(specs.first?.environment[variable] == specs.last?.environment[variable])
    }
  }

  // @use-case:end workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#unit-tests.a-continuation-gets-the-same-directories

  // @use-case:workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#unit-tests.a-bad-also-variable-is-refused-at-load
  @Test(arguments: [
    (#"["lower_case"]"#, Refusal.invalidEnvironmentVariable(at: "cli.c.isolate.also")),
    (#"["PATH"]"#, .protectedVariable(at: "cli.c.isolate.also")),
    (#"["TEST_HOME"]"#, .conflicts(at: "cli.c.isolate.also", with: "isolate.var")),
    (#"["TEST_DATA", "TEST_DATA"]"#, .duplicateElements(at: "cli.c.isolate.also")),
  ])
  func `a bad also variable is refused at load, naming the key`(
    _ also: String,
    _ refusal: Refusal,
  ) throws {
    #expect(try Self.refusals(also: also) == [refusal])
  }

  @Test func `the row's mcp_variable cannot also be isolated`() throws {
    let extra = """
    mcp_protocol = "2026-07-28"
    mcp_variable = "TEST_DATA"
    mcp_variable_format = "mcp_servers_json"
    """
    #expect(try Self.refusals(also: #"["TEST_DATA"]"#, extra: extra) == [
      .conflicts(at: "cli.c.mcp_variable", with: "isolate.also"),
    ])
  }

  @Test func `a good also list loads into the row`() throws {
    let outcome = try V1Loader().load(Self.document(also: #"["TEST_DATA", "TEST_STATE"]"#))
    #expect(outcome.refusals.isEmpty)
    let row = try #require(outcome.configuration?.clis["c"])
    #expect(row.isolation?.also == ["TEST_DATA", "TEST_STATE"])
  }
  // @use-case:end workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#unit-tests.a-bad-also-variable-is-refused-at-load
}

// MARK: - Helpers

private extension AnIsolatedRowCanGiveMoreVariablesHomesOfTheirOwnTests {
  static let first = RecordStage.mint(seed: 71)
  static let second = RecordStage.mint(seed: 72)

  static func request(_ id: DispatchID) -> LaunchRequest {
    LaunchRequest(
      id: id,
      intent: "more isolated homes",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first"),
    )
  }

  /// A row isolating TEST_HOME with a seed, and TEST_DATA and TEST_STATE too.
  static func row(root: TemporaryRoot) throws -> CLI {
    let seed = root.url.appending(path: "seed.json")
    try Data("seed".utf8).write(to: seed)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: seed.path)
    var row = LaunchStage.minimalRow()
    row.isolation = Isolation(
      variable: "TEST_HOME",
      seed: seed.path,
      also: ["TEST_DATA", "TEST_STATE"],
    )
    return row
  }

  static func launcher(_ row: CLI, root: URL, spawner: MockSpawner) -> Launcher {
    Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: FileRecordStore(root: root),
      output: FileOutputStore(root: root),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      clock: ManualClock(),
    )
  }

  static func document(also: String, extra: String = "") throws -> [String: ConfigValue] {
    let text = """
    schema = 1
    [cli.c]
    executable = "/bin/echo"
    args = ["{task}"]
    task_delivery = "argv"
    approval = "auto"
    \(extra)
    [cli.c.isolate]
    var = "TEST_HOME"
    seed = ""
    also = \(also)
    """
    return try TOMLDocumentReader().read(text)
  }

  static func refusals(also: String, extra: String = "") throws -> [Refusal] {
    try V1Loader().load(document(also: also, extra: extra)).refusals
  }
}
