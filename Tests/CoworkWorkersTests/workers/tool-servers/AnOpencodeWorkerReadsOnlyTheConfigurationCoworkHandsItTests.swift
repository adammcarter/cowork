import CoworkConfig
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
    #expect(try FileManager.default.contentsOfDirectory(atPath: home).isEmpty)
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
}

// MARK: - Helpers

private extension AnOpencodeWorkerReadsOnlyTheConfigurationCoworkHandsItTests {
  static let first = WaitStage.mint(seed: 61)
  static let second = WaitStage.mint(seed: 62)

  static func request(_ id: DispatchID) -> LaunchRequest {
    LaunchRequest(
      id: id,
      intent: "isolated configuration",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first"),
    )
  }

  static func launcher(root: URL, spawner: MockSpawner) throws -> Launcher {
    let records = FileRecordStore(root: root)
    return try Launcher(
      configuration: MockScriptedConfiguration.oneRow(templateRow(), named: "opencode"),
      records: records,
      output: FileOutputStore(root: root),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      clock: ManualClock(),
    )
  }

  /// The row the shipped template declares, loaded as a user's configuration would be.
  static func templateRow() throws -> CLI {
    let url = PackageRoot.url.appending(path: "templates/opencode.toml.template")
    let text = try String(contentsOf: url, encoding: .utf8)
    let document = try TOMLDocumentReader().read("schema = 1\n" + text)
    let outcome = CompatibleLoader().load(document)
    let configuration = try #require(outcome.configuration, "\(outcome)")
    return try #require(configuration.clis["opencode"] as? CLI)
  }
}
